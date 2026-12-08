import * as ort from '/runtime/ort.webgpu.min.mjs';
import {
  AutoTokenizer,
  WhisperFeatureExtractor,
  env as hfEnv,
} from '/runtime/transformers.min.js';

ort.env.wasm.wasmPaths = `${self.location.origin}/runtime/`;
// Keep single-threaded WASM so iOS WKWebView does not require COOP/COEP SharedArrayBuffer headers
ort.env.wasm.numThreads = 1;

hfEnv.allowRemoteModels = false;
hfEnv.allowLocalModels = true;
hfEnv.localModelPath = '/models/';

const MODEL_NAME = 'qwen3-asr-0.6b-webgpu';
const MODEL_BASE_URL = `/models/${MODEL_NAME}`;

const EOS_IM_END = 151645;
const EOS_ENDOFTEXT = 151643;
const TOKEN_ASR_TEXT = 151704; // '<asr_text>'
const NUM_LAYERS = 28;
const NUM_KV_HEADS = 8;
const HEAD_DIM = 128;
const HIDDEN_SIZE = 1024;
const VOCAB_SIZE = 151936;
const ASR_TEXT_TAG = '<asr_text>';

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const yieldUiFrame = () => new Promise((r) => setTimeout(r, 0));

const PUNCT_OR_SPACE_RE = /^[\s，。？！、；：「」『』（）《》〈〉…—,.?!;:'"()\[\]\-]+$/;

// Sample Wu lexical variant groups from Data/extra/lexical_variants.tsv (Simplified & Traditional)
const WU_LEXICAL_VARIANT_GROUPS = [
  ['合算', '佮算', '格算'],
  ['白相', '薄相', '孛相'],
  ['戇大', '戇度', '戇徒'],
  ['憨大', '憨度', '憨徒'],
  ['鬧猛', '鬧忙'],
  ['闹猛', '闹忙'],
  ['軋鬧猛', '軋鬧忙'],
  ['轧闹猛', '轧闹忙'],
  ['弄堂', '衖堂'],
  ['霍閃', '豁閃', '霍顯'],
  ['霍闪', '豁闪', '霍显'],
  ['觸霉頭', '觸楣頭'],
  ['触霉头', '触楣头'],
  ['搞七捻三', '搞七念三', '搞七廿三'],
  ['冊那', '戳㑚', '戳那'],
  ['册那', '戳那'],
  ['軋山河', '搿山河', '嘎山胡'],
  ['轧山河', '搿山河', '嘎山胡'],
  ['一道', '一淘'],
  ['一塌刮子', '一塌括子'],
  ['小囡', '小囝'],
  ['推板', '推扳'],
  ['來死', '來西'],
  ['来死', '来西'],
  ['閒話', '言話'],
  ['闲话', '言话'],
  ['上海閒話', '上海言話'],
  ['上海闲话', '上海言话'],
  ['講閒話', '講言話'],
  ['讲闲话', '讲言话'],
  ['舊年子', '舊年仔'],
  ['旧年子', '旧年仔'],
  ['昨日子', '昨日仔'],
  ['老底子', '老底仔'],
];

const HasNativeFloat16 = typeof Float16Array !== 'undefined';

function toFloat16Array(f32) {
  if (HasNativeFloat16) {
    return new Float16Array(f32);
  }
  const out = new Uint16Array(f32.length);
  const view = new DataView(new ArrayBuffer(4));
  for (let i = 0; i < f32.length; i++) {
    view.setFloat32(0, f32[i], true);
    const x = view.getUint32(0, true);
    const sign = (x >>> 16) & 0x8000;
    let exp = ((x >>> 23) & 0xff) - 127 + 15;
    let mant = (x >>> 13) & 0x03ff;
    if (exp <= 0) {
      out[i] = sign;
    } else if (exp >= 31) {
      out[i] = sign | 0x7c00;
    } else {
      out[i] = sign | (exp << 10) | mant;
    }
  }
  return out;
}

export function parseQwen3AsrOutput(rawText, forcedLanguage = null) {
  if (forcedLanguage && forcedLanguage !== 'auto') {
    return {
      language: forcedLanguage,
      text: rawText.trimStart(),
      raw: rawText,
    };
  }
  const idx = rawText.indexOf(ASR_TEXT_TAG);
  if (idx === -1) {
    return {
      language: '',
      text: '',
      raw: rawText,
    };
  }
  const header = rawText.slice(0, idx).trim();
  const lang = header.startsWith('language ') ? header.slice('language '.length).trim() : header;
  const text = rawText.slice(idx + ASR_TEXT_TAG.length).trimStart();
  return { language: lang, text, raw: rawText };
}

/**
 * Computes UTF-8-safe prefix rollback token IDs following Qwen3-ASR's official streaming strategy:
 * - Wait until `chunkId >= unfixedChunkNum`
 * - Roll back last `unfixedTokenNum` tokens so unstable boundary syllables can still self-correct
 * - Never slice before `<asr_text>` (when language is auto-detected) or mid-UTF8 character (`\ufffd`)
 */
export function computeRollbackPrefixIds(tokenizer, prevAllIds, {
  chunkId,
  unfixedChunkNum = 2,
  unfixedTokenNum = 5,
  forcedLanguage = null,
}) {
  if (!prevAllIds || prevAllIds.length === 0 || chunkId < unfixedChunkNum) {
    return [];
  }

  let minEndIdx = 0;
  if (!forcedLanguage || forcedLanguage === 'auto') {
    const tagPos = prevAllIds.indexOf(TOKEN_ASR_TEXT);
    if (tagPos === -1) return [];
    minEndIdx = tagPos + 1; // Keep at least `language X<asr_text>` intact
  }

  let k = unfixedTokenNum;
  while (true) {
    const endIdx = prevAllIds.length - k;
    if (endIdx <= minEndIdx) {
      return prevAllIds.slice(0, minEndIdx);
    }
    const candidateIds = prevAllIds.slice(0, endIdx);
    const decoded = tokenizer.decode(candidateIds, { skip_special_tokens: false });
    if (!decoded.includes('\ufffd')) {
      return candidateIds;
    }
    k += 1;
  }
}

export class Qwen3AsrWebGpuEngine {
  constructor() {
    this.tokenizer = null;
    this.featureExtractor = null;
    this.audioSession = null;
    this.embedSession = null;
    this.lmSession = null;
    this.useGpuKvBind = true;
    this.busy = false;
    this.abortRequested = false;
  }

  get isLoaded() {
    return Boolean(this.tokenizer && this.featureExtractor);
  }

  requestAbort() {
    if (this.busy) {
      this.abortRequested = true;
    }
  }

  async load(onStatus = () => {}) {
    if (this.isLoaded) return;
    if (typeof navigator === 'undefined' || !navigator.gpu) {
      throw new Error('當前 WebKit 環境未啟用 WebGPU');
    }
    const cleanErr = (stage, err) => {
      const raw = `${err?.message || err || '未知錯誤'}`
        .replace(/^Can't create a session\.\s*ERROR_CODE:\s*\d+,\s*ERROR_MESSAGE:\s*/i, '');
      return new Error(`[${stage}] ${raw}`);
    };
    const t0 = performance.now();

    const fetchBytesOnce = async (url) => {
      const r = await fetch(url, { cache: 'no-store' });
      if (!r.ok) throw new Error(`HTTP ${r.status} (${url})`);
      return new Uint8Array(await r.arrayBuffer());
    };

    onStatus('載入語音模型 (1/2)…');
    try {
      this.tokenizer = await AutoTokenizer.from_pretrained(MODEL_NAME, {
        local_files_only: true,
      });
      const procResp = await fetch(`${MODEL_BASE_URL}/processor_config.json`);
      const procJson = await procResp.json();
      this.featureExtractor = new WhisperFeatureExtractor(procJson.feature_extractor);
    } catch (err) {
      throw cleanErr('Tokenizer', err);
    }

    // 預熱期（用戶按住講話期間）僅載入 210MB audio.onnx（總佔用 ~270MB，遠低於 Jetsam 紅線）；
    // 待鬆手跑完 45ms Encoder 取得 <200KB audio_embeds 後立即 release() 釋放 210MB，再載入 embed+lm (~458MB)，兩階段絕不重疊！
    onStatus('載入語音模型 (2/2)…');
    const tAudio0 = performance.now();
    if (!this.audioSession) {
      try {
        await this.embedSession?.release?.();
        await this.lmSession?.release?.();
        this.embedSession = null;
        this.lmSession = null;
        this.audioSession = await ort.InferenceSession.create(`${MODEL_BASE_URL}/audio.onnx`, {
          executionProviders: ['webgpu'],
          graphOptimizationLevel: 'disabled',
        });
      } catch (err) {
        throw cleanErr('Encoder', err);
      }
    }
    const audioMs = Math.round(performance.now() - tAudio0);
    const totalMs = Math.round(performance.now() - t0);

    onStatus(`就緒（預熱 ${(totalMs / 1000).toFixed(2)}s）`);
    return { totalMs, audioMs, embedMs: 0, lmMs: 0, gpuKv: this.useGpuKvBind };
  }

  async _ensureDecoderStageLoaded() {
    if (!this.embedSession) {
      this.embedSession = await ort.InferenceSession.create(`${MODEL_BASE_URL}/embed.onnx`, {
        executionProviders: ['webgpu'],
        graphOptimizationLevel: 'disabled',
      });
      await sleep(40);
    }
    if (!this.lmSession) {
      const preferredOutputLocation = {};
      for (let i = 0; i < NUM_LAYERS; i++) {
        preferredOutputLocation[`present.${i}.key`] = 'gpu-buffer';
        preferredOutputLocation[`present.${i}.value`] = 'gpu-buffer';
      }
      try {
        this.lmSession = await ort.InferenceSession.create(`${MODEL_BASE_URL}/lm/model.onnx`, {
          executionProviders: ['webgpu'],
          enableGraphCapture: false,
          externalData: [
            {
              path: 'model.onnx.data',
              data: `${MODEL_BASE_URL}/lm/model.onnx.data`,
            },
          ],
          preferredOutputLocation,
          graphOptimizationLevel: 'disabled',
        });
        this.useGpuKvBind = true;
      } catch (gpuBindErr) {
        console.warn('GPU KV output binding fallback to standard WebGPU session:', gpuBindErr);
        await this._recreateLmWithoutGpuBind();
      }
    }
  }

  async _recreateLmWithoutGpuBind() {
    await this.lmSession?.release?.();
    this.lmSession = await ort.InferenceSession.create(`${MODEL_BASE_URL}/lm/model.onnx`, {
      executionProviders: ['webgpu'],
      enableGraphCapture: false,
      externalData: [
        {
          path: 'model.onnx.data',
          data: `${MODEL_BASE_URL}/lm/model.onnx.data`,
        },
      ],
      graphOptimizationLevel: 'disabled',
    });
    this.useGpuKvBind = false;
  }

  async unload() {
    this.requestAbort();
    await this.audioSession?.release?.();
    await this.embedSession?.release?.();
    await this.lmSession?.release?.();
    this.audioSession = null;
    this.embedSession = null;
    this.lmSession = null;
    this.tokenizer = null;
    this.featureExtractor = null;
  }

  /**
   * Stage 1 (Isolated WebContent Process): Runs ONLY Whisper Log-Mel + 210MB `audio.onnx` (~265MB peak),
   * returning <200KB `audioEmbeds` Float32Array so the caller can tear down this WebContent process
   * (reclaiming 100% of dirty WASM linear memory) before launching Stage 2.
   */
  async encodeAudioOnly(audio16k, onStatus = () => {}) {
    if (typeof navigator === 'undefined' || !navigator.gpu) {
      throw new Error('當前 WebKit 環境未啟用 WebGPU');
    }
    this.busy = true;
    this.abortRequested = false;
    try {
      onStatus('提取語音聲學特徵…');
      if (!this.featureExtractor) {
        const procResp = await fetch(`${MODEL_BASE_URL}/processor_config.json`);
        const procJson = await procResp.json();
        this.featureExtractor = new WhisperFeatureExtractor(procJson.feature_extractor);
      }

      let waveform = audio16k;
      if (waveform.length < 8000) {
        const padded = new Float32Array(8000);
        padded.set(waveform);
        waveform = padded;
      }

      const tMel0 = performance.now();
      const validFrames = Math.min(Math.floor(waveform.length / 160), 3000);
      const paddedFrames = Math.max(100, Math.ceil(validFrames / 100) * 100);
      const rawFeat = await this.featureExtractor._extract_fbank_features(
        waveform.length > 480000 ? waveform.subarray(0, 480000) : waveform
      );
      const featFrames = rawFeat.dims[1];
      const usedFrames = Math.min(validFrames, featFrames);
      const paddedMel = new Float32Array(128 * paddedFrames);
      for (let m = 0; m < 128; m++) {
        paddedMel.set(
          rawFeat.data.subarray(m * featFrames, m * featFrames + usedFrames),
          m * paddedFrames
        );
      }
      const melMs = Math.round(performance.now() - tMel0);
      if (this.abortRequested) return { aborted: true };

      const tEnc0 = performance.now();
      if (!this.audioSession) {
        this.audioSession = await ort.InferenceSession.create(`${MODEL_BASE_URL}/audio.onnx`, {
          executionProviders: ['webgpu'],
          graphOptimizationLevel: 'disabled',
        });
      }
      const melTensor = new ort.Tensor('float32', paddedMel, [1, 128, paddedFrames]);
      const validTensor = new ort.Tensor('int64', new BigInt64Array([BigInt(usedFrames)]), [1]);
      let audioEmbeds;
      let audioLen = 0;
      try {
        const encOut = await this.audioSession.run({
          input_features: melTensor,
          valid_frames: validTensor,
        });
        audioLen = encOut.audio_embeds.dims[1];
        audioEmbeds = new Float32Array(encOut.audio_embeds.data);
        try { encOut.audio_embeds?.dispose?.(); } catch (_) {}
      } finally {
        try { await this.audioSession?.release?.(); } catch (_) {}
        this.audioSession = null;
      }
      const encMs = Math.round(performance.now() - tEnc0);
      return {
        aborted: this.abortRequested,
        audioEmbeds,
        audioLen,
        audioSec: waveform.length / 16000,
        melMs,
        encMs,
      };
    } finally {
      this.busy = false;
      this.abortRequested = false;
    }
  }

  /**
   * Stage 2 (Fresh Isolated WebContent Process): Loads ONLY Tokenizer + `embed.onnx` (97MB) + `lm` (361MB)
   * with zero dirty WASM pages from `audio.onnx`, streaming tokens via `onPartial` and returning Top-K Softmax `segments`.
   */
  async decodeFromAudioEmbeds(audioEmbeds, audioLen, audioSec, opts = {}) {
    if (typeof navigator === 'undefined' || !navigator.gpu) {
      throw new Error('當前 WebKit 環境未啟用 WebGPU');
    }
    this.busy = true;
    this.abortRequested = false;

    const {
      language = 'Chinese',
      context = '',
      assistantPrefixIds = [],
      maxNewTokens = 160,
      yieldEvery = 1,
      collectAlternatives = true,
      confidenceThreshold = 0.90,
      enableVariantLookup = false,
      onStatus = () => {},
      onPartial = null,
    } = opts;

    let pastKv = null;
    try {
      const tStart = performance.now();
      if (!this.tokenizer) {
        onStatus('載入語言解碼器…');
        this.tokenizer = await AutoTokenizer.from_pretrained(MODEL_NAME, {
          local_files_only: true,
        });
      }
      if (this.abortRequested) return { aborted: true };

      await this._ensureDecoderStageLoaded();
      if (this.abortRequested) return { aborted: true };

      const prefixStr = `<|im_start|>system\n${context}<|im_end|>\n<|im_start|>user\n<|audio_start|>`;
      const forcedLang = language && language !== 'auto' ? language : null;
      const suffixBaseStr = forcedLang
        ? `<|audio_end|><|im_end|>\n<|im_start|>assistant\nlanguage ${forcedLang}${ASR_TEXT_TAG}`
        : `<|audio_end|><|im_end|>\n<|im_start|>assistant\n`;

      const prefixIds = this.tokenizer.encode(prefixStr, { add_special_tokens: false });
      const suffixBaseIds = this.tokenizer.encode(suffixBaseStr, { add_special_tokens: false });
      const suffixIds = assistantPrefixIds.length > 0
        ? [...suffixBaseIds, ...assistantPrefixIds]
        : suffixBaseIds;

      const textEmbeds = await this.embedTokens([...prefixIds, ...suffixIds]);
      const P = prefixIds.length;
      const S = suffixIds.length;
      const totalPrefillLen = P + audioLen + S;

      const combinedF32 = new Float32Array(totalPrefillLen * HIDDEN_SIZE);
      combinedF32.set(textEmbeds.subarray(0, P * HIDDEN_SIZE), 0);
      combinedF32.set(audioEmbeds, P * HIDDEN_SIZE);
      combinedF32.set(textEmbeds.subarray(P * HIDDEN_SIZE, (P + S) * HIDDEN_SIZE), (P + audioLen) * HIDDEN_SIZE);

      const tPrefill0 = performance.now();
      const emptyF16 = toFloat16Array(new Float32Array(0));
      pastKv = {};
      for (let i = 0; i < NUM_LAYERS; i++) {
        pastKv[`past_key_values.${i}.key`] = new ort.Tensor('float16', emptyF16, [1, NUM_KV_HEADS, 0, HEAD_DIM]);
        pastKv[`past_key_values.${i}.value`] = new ort.Tensor('float16', emptyF16, [1, NUM_KV_HEADS, 0, HEAD_DIM]);
      }

      const prefillMask = new BigInt64Array(totalPrefillLen);
      prefillMask.fill(1n);
      const prefillFeeds = {
        inputs_embeds: new ort.Tensor('float16', toFloat16Array(combinedF32), [1, totalPrefillLen, HIDDEN_SIZE]),
        attention_mask: new ort.Tensor('int64', prefillMask, [1, totalPrefillLen]),
        ...pastKv,
      };
      let lmOut;
      try {
        lmOut = await this.lmSession.run(prefillFeeds);
      } catch (runErr) {
        if (this.useGpuKvBind) {
          await this._recreateLmWithoutGpuBind();
          lmOut = await this.lmSession.run(prefillFeeds);
        } else {
          throw runErr;
        }
      }

      pastKv = {};
      for (let i = 0; i < NUM_LAYERS; i++) {
        pastKv[`past_key_values.${i}.key`] = lmOut[`present.${i}.key`];
        pastKv[`past_key_values.${i}.value`] = lmOut[`present.${i}.value`];
      }

      let nextToken = this.argmaxLastLogits(lmOut.logits.data, totalPrefillLen);
      const tokenStats = [];
      if (collectAlternatives) {
        const prefixPredictStart = P + audioLen + suffixBaseIds.length - 1;
        for (let m = 0; m < assistantPrefixIds.length; m++) {
          tokenStats.push(this.analyzePositionLogits(lmOut.logits.data, prefixPredictStart + m, assistantPrefixIds[m], 5));
        }
      }
      let pendingNextTokenStat = collectAlternatives
        ? this.analyzePositionLogits(lmOut.logits.data, totalPrefillLen - 1, nextToken, 5)
        : null;
      try { lmOut.logits?.dispose?.(); } catch (_) {}
      const prefillMs = Math.round(performance.now() - tPrefill0);

      const stableDecoded = assistantPrefixIds.length > 0
        ? parseQwen3AsrOutput(this.tokenizer.decode(assistantPrefixIds, { skip_special_tokens: false }), forcedLang).text
        : '';

      const tDec0 = performance.now();
      const generatedIds = [];
      let totalSeqLen = totalPrefillLen;

      for (let step = 0; step < maxNewTokens; step++) {
        if (this.abortRequested) break;
        if (nextToken === EOS_IM_END || nextToken === EOS_ENDOFTEXT) break;

        generatedIds.push(nextToken);
        if (collectAlternatives && pendingNextTokenStat) {
          tokenStats.push(pendingNextTokenStat);
        }

        if (onPartial) {
          const allIds = assistantPrefixIds.length > 0 ? [...assistantPrefixIds, ...generatedIds] : generatedIds;
          const partialRaw = this.tokenizer.decode(allIds, { skip_special_tokens: false });
          const parsed = parseQwen3AsrOutput(partialRaw, forcedLang);
          const tailText = parsed.text.startsWith(stableDecoded)
            ? parsed.text.slice(stableDecoded.length)
            : parsed.text;
          onPartial({
            ...parsed,
            stableText: stableDecoded,
            tailText,
            newTokens: generatedIds.length,
          });
          if (yieldEvery > 0 && generatedIds.length % yieldEvery === 0) {
            await yieldUiFrame();
          }
        }

        const stepEmbedF32 = await this.embedTokens([nextToken]);
        totalSeqLen += 1;
        const stepMask = new BigInt64Array(totalSeqLen);
        stepMask.fill(1n);

        const nextOut = await this.lmSession.run({
          inputs_embeds: new ort.Tensor('float16', toFloat16Array(stepEmbedF32), [1, 1, HIDDEN_SIZE]),
          attention_mask: new ort.Tensor('int64', stepMask, [1, totalSeqLen]),
          ...pastKv,
        });

        const oldKv = pastKv;
        pastKv = {};
        for (let i = 0; i < NUM_LAYERS; i++) {
          pastKv[`past_key_values.${i}.key`] = nextOut[`present.${i}.key`];
          pastKv[`past_key_values.${i}.value`] = nextOut[`present.${i}.value`];
        }
        this.disposeKvCache(oldKv);

        nextToken = this.argmaxLastLogits(nextOut.logits.data, 1);
        if (collectAlternatives) {
          pendingNextTokenStat = this.analyzePositionLogits(nextOut.logits.data, 0, nextToken, 5);
        }
        try { nextOut.logits?.dispose?.(); } catch (_) {}
      }

      const decodeMs = Math.round(performance.now() - tDec0);
      const totalMs = Math.round(performance.now() - tStart);
      const allTokenIds = assistantPrefixIds.length > 0
        ? [...assistantPrefixIds, ...generatedIds]
        : generatedIds;
      const rawDecoded = this.tokenizer.decode(allTokenIds, { skip_special_tokens: false });
      const parsed = parseQwen3AsrOutput(rawDecoded, forcedLang);
      const segments = collectAlternatives
        ? this.buildSegmentsFromTokenStats(allTokenIds, tokenStats, forcedLang, {
            confidenceThreshold,
            enableVariantLookup,
          })
        : [];

      return {
        ...parsed,
        aborted: this.abortRequested,
        segments,
        timings: { prefillMs, decodeMs, totalMs },
      };
    } finally {
      this.disposeKvCache(pastKv);
      try { await this.lmSession?.release?.(); } catch (_) {}
      try { await this.embedSession?.release?.(); } catch (_) {}
      this.lmSession = null;
      this.embedSession = null;
      this.busy = false;
      this.abortRequested = false;
    }
  }

  async embedTokens(ids) {
    const bigIds = new BigInt64Array(ids.length);
    for (let i = 0; i < ids.length; i++) bigIds[i] = BigInt(ids[i]);
    const inputTensor = new ort.Tensor('int64', bigIds, [1, ids.length]);
    const out = await this.embedSession.run({ input_ids: inputTensor });
    const copy = new Float32Array(out.embeds.data);
    try { out.embeds?.dispose?.(); } catch (_) {}
    return copy;
  }

  argmaxLastLogits(logitsData, seqLen) {
    const offset = (seqLen - 1) * VOCAB_SIZE;
    let bestId = 0;
    let bestVal = -Infinity;
    for (let i = 0; i < VOCAB_SIZE; i++) {
      const v = logitsData[offset + i];
      if (v > bestVal) {
        bestVal = v;
        bestId = i;
      }
    }
    return bestId;
  }

  /**
   * Computes exact full-vocab Softmax probability for `chosenId` + Top-K alternative token IDs
   * at sequence position `posIdx` within `logitsData` ([1, seqLen, 151936]).
   */
  analyzePositionLogits(logitsData, posIdx, chosenId, k = 5) {
    const offset = posIdx * VOCAB_SIZE;
    let maxVal = -Infinity;
    const topIds = new Int32Array(k).fill(-1);
    const topVals = new Float32Array(k).fill(-Infinity);

    for (let i = 0; i < VOCAB_SIZE; i++) {
      const v = logitsData[offset + i];
      if (v > maxVal) maxVal = v;
      if (v > topVals[k - 1]) {
        let ins = k - 1;
        while (ins > 0 && v > topVals[ins - 1]) {
          topVals[ins] = topVals[ins - 1];
          topIds[ins] = topIds[ins - 1];
          ins--;
        }
        topVals[ins] = v;
        topIds[ins] = i;
      }
    }

    let sumExp = 0;
    for (let i = 0; i < VOCAB_SIZE; i++) {
      sumExp += Math.exp(logitsData[offset + i] - maxVal);
    }

    const chosenProb = Math.exp(logitsData[offset + chosenId] - maxVal) / sumExp;
    const top = [];
    for (let j = 0; j < k; j++) {
      if (topIds[j] >= 0) {
        top.push({
          id: topIds[j],
          prob: Math.exp(topVals[j] - maxVal) / sumExp,
        });
      }
    }
    return { chosenId, prob: chosenProb, top };
  }

  /**
   * Converts per-token stats after `<asr_text>` into clean Unicode segments with uncertainty flags & alternatives.
   */
  buildSegmentsFromTokenStats(allTokenIds, tokenStats, forcedLang, {
    confidenceThreshold = 0.85,
    minAltProb = 0.025,
    enableVariantLookup = true,
  } = {}) {
    if (!allTokenIds.length || tokenStats.length !== allTokenIds.length) {
      return [];
    }

    let contentStartIdx = 0;
    if (!forcedLang || forcedLang === 'auto') {
      const tagPos = allTokenIds.indexOf(TOKEN_ASR_TEXT);
      if (tagPos === -1) return [];
      contentStartIdx = tagPos + 1;
    }

    // 1. Group multi-byte UTF-8 BPE tokens into valid Unicode units
    const rawUnits = [];
    let i = contentStartIdx;
    while (i < allTokenIds.length) {
      let j = i + 1;
      let text = '';
      while (j <= allTokenIds.length) {
        text = this.tokenizer.decode(allTokenIds.slice(i, j), { skip_special_tokens: true });
        if (!text.includes('\ufffd')) break;
        j++;
      }
      if (!text) {
        i = j;
        continue;
      }

      const sliceStats = tokenStats.slice(i, j);
      const minProb = Math.min(...sliceStats.map((s) => s.prob));

      // Collect clean single-step alternatives when this unit is a single token (covers ~96% of CJK chars/words)
      const alternatives = [];
      const seen = new Set([text]);
      if (j - i === 1) {
        for (const cand of sliceStats[0].top) {
          if (cand.id === allTokenIds[i] || cand.id >= 151643) continue;
          if (cand.prob < minAltProb) continue;
          const candText = this.tokenizer.decode([cand.id], { skip_special_tokens: true }).trim();
          if (!candText || candText.includes('\ufffd') || PUNCT_OR_SPACE_RE.test(candText)) continue;
          if (!seen.has(candText)) {
            seen.add(candText);
            alternatives.push({
              text: candText,
              prob: +cand.prob.toFixed(3),
              source: 'model',
            });
          }
        }
      } else {
        // Multi-byte UTF-8 character (e.g. 儂 / 喫 / 覅): check if first byte's top-k includes a complete 1-token char!
        for (const cand of sliceStats[0].top) {
          if (cand.id === allTokenIds[i] || cand.id >= 151643) continue;
          if (cand.prob < minAltProb) continue;
          const candText = this.tokenizer.decode([cand.id], { skip_special_tokens: true }).trim();
          if (!candText || candText.includes('\ufffd') || PUNCT_OR_SPACE_RE.test(candText)) continue;
          if (!seen.has(candText)) {
            seen.add(candText);
            alternatives.push({
              text: candText,
              prob: +cand.prob.toFixed(3),
              source: 'model',
            });
          }
        }
      }

      const isPunct = PUNCT_OR_SPACE_RE.test(text);
      const uncertain = !isPunct && minProb < confidenceThreshold && alternatives.length > 0;

      rawUnits.push({
        text,
        prob: +minProb.toFixed(3),
        isPunct,
        isWuVariant: false,
        uncertain,
        alternatives,
      });
      i = j;
    }

    // Strip leading whitespace on first unit to match `.trimStart()`
    if (rawUnits.length > 0) {
      rawUnits[0].text = rawUnits[0].text.trimStart();
      if (!rawUnits[0].text) rawUnits.shift();
    }

    // 2. Optionally overlay multi-character Wu lexical variant groups (e.g. 格算/合算/佮算, 闲话/言话)
    if (!enableVariantLookup || rawUnits.length === 0) {
      return rawUnits;
    }

    const merged = [];
    let u = 0;
    while (u < rawUnits.length) {
      let matchedGroup = null;
      let matchedSpanLen = 0;
      let matchedText = '';

      // Try matching 1..4 consecutive units against WU_LEXICAL_VARIANT_GROUPS
      let acc = '';
      for (let span = 1; span <= 4 && u + span <= rawUnits.length; span++) {
        acc += rawUnits[u + span - 1].text;
        for (const grp of WU_LEXICAL_VARIANT_GROUPS) {
          if (grp.includes(acc)) {
            matchedGroup = grp;
            matchedSpanLen = span;
            matchedText = acc;
          }
        }
      }

      if (matchedGroup) {
        const sub = rawUnits.slice(u, u + matchedSpanLen);
        const minProb = Math.min(...sub.map((s) => s.prob));
        const alts = [];
        const seen = new Set([matchedText]);
        for (const v of matchedGroup) {
          if (!seen.has(v)) {
            seen.add(v);
            alts.push({ text: v, prob: null, source: 'wu_variant' });
          }
        }
        // Keep any acoustic alternatives if it was a 1-unit match
        if (matchedSpanLen === 1) {
          for (const a of sub[0].alternatives) {
            if (!seen.has(a.text)) {
              seen.add(a.text);
              alts.push(a);
            }
          }
        }
        merged.push({
          text: matchedText,
          prob: +minProb.toFixed(3),
          isPunct: false,
          isWuVariant: true,
          uncertain: true,
          alternatives: alts,
        });
        u += matchedSpanLen;
      } else {
        merged.push(rawUnits[u]);
        u += 1;
      }
    }

    return merged;
  }

  disposeKvCache(kv) {
    if (!kv) return;
    for (const t of Object.values(kv)) {
      if (t && typeof t.dispose === 'function') {
        try {
          t.dispose();
        } catch (_) {}
      }
    }
  }

  /**
   * @param {Float32Array} audio16k Mono 16kHz PCM in [-1, 1]
   * @param {object} opts {
   *   language?: string,
   *   context?: string,
   *   assistantPrefixIds?: number[], // Confirmed prefix token IDs for fast streaming prefill
   *   maxNewTokens?: number,
   *   yieldEvery?: number,           // Yield UI frame every N tokens so text visibly streams
   *   onPartial?: (state) => void,
   * }
   */
  async transcribe(audio16k, opts = {}) {
    if (!this.isLoaded) throw new Error('模型尚未載入');
    if (this.busy) throw new Error('上一句仍在識別中');
    this.busy = true;
    this.abortRequested = false;

    const {
      language = 'Chinese',
      context = '',
      assistantPrefixIds = [],
      maxNewTokens = 160,
      yieldEvery = 2,
      collectAlternatives = false,
      confidenceThreshold = 0.85,
      enableVariantLookup = true,
      onPartial = null,
    } = opts;

    let pastKv = null;
    try {
      const tStart = performance.now();

      let waveform = audio16k;
      if (waveform.length < 8000) {
        const padded = new Float32Array(8000);
        padded.set(waveform);
        waveform = padded;
      }

      // 1. 128-bin Whisper Slaney Log-Mel
      const tMel0 = performance.now();
      const validFrames = Math.min(Math.floor(waveform.length / 160), 3000);
      const paddedFrames = Math.max(100, Math.ceil(validFrames / 100) * 100);
      const rawFeat = await this.featureExtractor._extract_fbank_features(
        waveform.length > 480000 ? waveform.subarray(0, 480000) : waveform
      );
      const featFrames = rawFeat.dims[1];
      const usedFrames = Math.min(validFrames, featFrames);
      const paddedMel = new Float32Array(128 * paddedFrames);
      for (let m = 0; m < 128; m++) {
        paddedMel.set(
          rawFeat.data.subarray(m * featFrames, m * featFrames + usedFrames),
          m * paddedFrames
        );
      }
      const melMs = Math.round(performance.now() - tMel0);

      if (this.abortRequested) return { aborted: true };

      // 2. Stage 1 — Audio Encoder（嚴格先確保 embed/lm 已釋放 -> 執行 audio.onnx -> 複製 <200KB audio_embeds -> 立即 release() 釋放 210MB！）
      const tEnc0 = performance.now();
      if (this.lmSession || this.embedSession) {
        try { await this.lmSession?.release?.(); } catch (_) {}
        try { await this.embedSession?.release?.(); } catch (_) {}
        this.lmSession = null;
        this.embedSession = null;
        await sleep(40);
      }
      if (!this.audioSession) {
        this.audioSession = await ort.InferenceSession.create(`${MODEL_BASE_URL}/audio.onnx`, {
          executionProviders: ['webgpu'],
          graphOptimizationLevel: 'disabled',
        });
      }
      const melTensor = new ort.Tensor('float32', paddedMel, [1, 128, paddedFrames]);
      const validTensor = new ort.Tensor('int64', new BigInt64Array([BigInt(usedFrames)]), [1]);
      let audioEmbeds;
      let audioLen = 0;
      try {
        const encOut = await this.audioSession.run({
          input_features: melTensor,
          valid_frames: validTensor,
        });
        audioLen = encOut.audio_embeds.dims[1];
        audioEmbeds = new Float32Array(encOut.audio_embeds.data);
        try { encOut.audio_embeds?.dispose?.(); } catch (_) {}
      } finally {
        try { await this.audioSession?.release?.(); } catch (_) {}
        this.audioSession = null;
      }
      await sleep(50);
      const encMs = Math.round(performance.now() - tEnc0);

      if (this.abortRequested) return { aborted: true };

      // Stage 2 — 在 audio.onnx 完全釋放後才載入 embed.onnx (97MB) + lm (361MB)，WebContent 峰值僅 ~460MB，徹底杜絕 Jetsam OOM！
      await this._ensureDecoderStageLoaded();

      // 3. Prompt + Confirmed Streaming Prefix Embeddings
      const prefixStr = `<|im_start|>system\n${context}<|im_end|>\n<|im_start|>user\n<|audio_start|>`;
      const forcedLang = language && language !== 'auto' ? language : null;
      const suffixBaseStr = forcedLang
        ? `<|audio_end|><|im_end|>\n<|im_start|>assistant\nlanguage ${forcedLang}${ASR_TEXT_TAG}`
        : `<|audio_end|><|im_end|>\n<|im_start|>assistant\n`;

      const prefixIds = this.tokenizer.encode(prefixStr, { add_special_tokens: false });
      const suffixBaseIds = this.tokenizer.encode(suffixBaseStr, { add_special_tokens: false });
      const suffixIds = assistantPrefixIds.length > 0
        ? [...suffixBaseIds, ...assistantPrefixIds]
        : suffixBaseIds;

      const textEmbeds = await this.embedTokens([...prefixIds, ...suffixIds]);

      const P = prefixIds.length;
      const S = suffixIds.length;
      const totalPrefillLen = P + audioLen + S;

      const combinedF32 = new Float32Array(totalPrefillLen * HIDDEN_SIZE);
      combinedF32.set(textEmbeds.subarray(0, P * HIDDEN_SIZE), 0);
      combinedF32.set(audioEmbeds, P * HIDDEN_SIZE);
      combinedF32.set(textEmbeds.subarray(P * HIDDEN_SIZE, (P + S) * HIDDEN_SIZE), (P + audioLen) * HIDDEN_SIZE);

      // 4. Prefill LM Decoder (processes audio + locked prefix in 1 parallel GPU pass!)
      const tPrefill0 = performance.now();
      const emptyF16 = toFloat16Array(new Float32Array(0));
      pastKv = {};
      for (let i = 0; i < NUM_LAYERS; i++) {
        pastKv[`past_key_values.${i}.key`] = new ort.Tensor('float16', emptyF16, [1, NUM_KV_HEADS, 0, HEAD_DIM]);
        pastKv[`past_key_values.${i}.value`] = new ort.Tensor('float16', emptyF16, [1, NUM_KV_HEADS, 0, HEAD_DIM]);
      }

      const prefillMask = new BigInt64Array(totalPrefillLen);
      prefillMask.fill(1n);

      const prefillFeeds = {
        inputs_embeds: new ort.Tensor('float16', toFloat16Array(combinedF32), [1, totalPrefillLen, HIDDEN_SIZE]),
        attention_mask: new ort.Tensor('int64', prefillMask, [1, totalPrefillLen]),
        ...pastKv,
      };
      let lmOut;
      try {
        lmOut = await this.lmSession.run(prefillFeeds);
      } catch (runErr) {
        if (this.useGpuKvBind) {
          console.warn('Prefill GPU KV bind failed in WebKit, retrying without GPU bind:', runErr);
          await this._recreateLmWithoutGpuBind();
          lmOut = await this.lmSession.run(prefillFeeds);
        } else {
          throw runErr;
        }
      }

      pastKv = {};
      for (let i = 0; i < NUM_LAYERS; i++) {
        pastKv[`past_key_values.${i}.key`] = lmOut[`present.${i}.key`];
        pastKv[`past_key_values.${i}.value`] = lmOut[`present.${i}.value`];
      }

      let nextToken = this.argmaxLastLogits(lmOut.logits.data, totalPrefillLen);
      const tokenStats = [];
      if (collectAlternatives) {
        // Extract full-audio posterior probabilities for any locked assistantPrefixIds directly from prefill logits!
        const prefixPredictStart = P + audioLen + suffixBaseIds.length - 1;
        for (let m = 0; m < assistantPrefixIds.length; m++) {
          tokenStats.push(this.analyzePositionLogits(lmOut.logits.data, prefixPredictStart + m, assistantPrefixIds[m], 5));
        }
      }
      let pendingNextTokenStat = collectAlternatives
        ? this.analyzePositionLogits(lmOut.logits.data, totalPrefillLen - 1, nextToken, 5)
        : null;
      // 立即釋放巨大的 prefill logits 張量（[1, seqLen, 151936] 可達 80~170MB！）
      try { lmOut.logits?.dispose?.(); } catch (_) {}
      const prefillMs = Math.round(performance.now() - tPrefill0);

      const stableDecoded = assistantPrefixIds.length > 0
        ? parseQwen3AsrOutput(this.tokenizer.decode(assistantPrefixIds, { skip_special_tokens: false }), forcedLang).text
        : '';

      // 5. Autoregressive Greedy Decode Loop (only needs to decode newly spoken tail!)
      const tDec0 = performance.now();
      const generatedIds = [];
      let totalSeqLen = totalPrefillLen;

      for (let step = 0; step < maxNewTokens; step++) {
        if (this.abortRequested) {
          break;
        }
        if (nextToken === EOS_IM_END || nextToken === EOS_ENDOFTEXT) {
          break;
        }
        generatedIds.push(nextToken);
        if (collectAlternatives && pendingNextTokenStat) {
          tokenStats.push(pendingNextTokenStat);
        }

        if (onPartial) {
          const allIds = assistantPrefixIds.length > 0 ? [...assistantPrefixIds, ...generatedIds] : generatedIds;
          const partialRaw = this.tokenizer.decode(allIds, { skip_special_tokens: false });
          const parsed = parseQwen3AsrOutput(partialRaw, forcedLang);
          const tailText = parsed.text.startsWith(stableDecoded)
            ? parsed.text.slice(stableDecoded.length)
            : parsed.text;
          onPartial({
            ...parsed,
            stableText: stableDecoded,
            tailText,
            newTokens: generatedIds.length,
          });
          if (yieldEvery > 0 && generatedIds.length % yieldEvery === 0) {
            await yieldUiFrame();
          }
        }

        const stepEmbedF32 = await this.embedTokens([nextToken]);
        totalSeqLen += 1;
        const stepMask = new BigInt64Array(totalSeqLen);
        stepMask.fill(1n);

        const nextOut = await this.lmSession.run({
          inputs_embeds: new ort.Tensor('float16', toFloat16Array(stepEmbedF32), [1, 1, HIDDEN_SIZE]),
          attention_mask: new ort.Tensor('int64', stepMask, [1, totalSeqLen]),
          ...pastKv,
        });

        const oldKv = pastKv;
        pastKv = {};
        for (let i = 0; i < NUM_LAYERS; i++) {
          pastKv[`past_key_values.${i}.key`] = nextOut[`present.${i}.key`];
          pastKv[`past_key_values.${i}.value`] = nextOut[`present.${i}.value`];
        }
        this.disposeKvCache(oldKv);

        nextToken = this.argmaxLastLogits(nextOut.logits.data, 1);
        if (collectAlternatives) {
          pendingNextTokenStat = this.analyzePositionLogits(nextOut.logits.data, 0, nextToken, 5);
        }
        try { nextOut.logits?.dispose?.(); } catch (_) {}
      }

      const decodeMs = Math.round(performance.now() - tDec0);
      const totalMs = Math.round(performance.now() - tStart);
      const allTokenIds = assistantPrefixIds.length > 0
        ? [...assistantPrefixIds, ...generatedIds]
        : generatedIds;
      const rawDecoded = this.tokenizer.decode(allTokenIds, { skip_special_tokens: false });
      const parsed = parseQwen3AsrOutput(rawDecoded, forcedLang);
      const segments = collectAlternatives
        ? this.buildSegmentsFromTokenStats(allTokenIds, tokenStats, forcedLang, {
            confidenceThreshold,
            enableVariantLookup,
          })
        : [];
      const audioSec = waveform.length / 16000;

      return {
        ...parsed,
        aborted: this.abortRequested,
        allTokenIds,
        segments,
        stableText: stableDecoded,
        tailText: parsed.text.startsWith(stableDecoded) ? parsed.text.slice(stableDecoded.length) : parsed.text,
        audioSec,
        tokens: generatedIds.length,
        prefixTokens: assistantPrefixIds.length,
        timings: {
          melMs,
          encMs,
          prefillMs,
          decodeMs,
          totalMs,
          rtf: +(totalMs / 1000 / audioSec).toFixed(3),
          tokPerSec: generatedIds.length > 0 && decodeMs > 0
            ? +((generatedIds.length / decodeMs) * 1000).toFixed(1)
            : 0,
        },
      };
    } finally {
      this.disposeKvCache(pastKv);
      try { await this.lmSession?.release?.(); } catch (_) {}
      try { await this.embedSession?.release?.(); } catch (_) {}
      this.lmSession = null;
      this.embedSession = null;
      this.busy = false;
      this.abortRequested = false;
    }
  }
}
