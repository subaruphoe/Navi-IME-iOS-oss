// Downsamples AudioContext input to 16 kHz mono Float32 chunks (100 ms per chunk)
// and computes RMS / Peak for UI meter and lightweight silence VAD.

class NaviPcmTapProcessor extends AudioWorkletProcessor {
  constructor(options) {
    super();
    const opts = options?.processorOptions || {};
    this.targetRate = opts.targetRate || 16000;
    this.chunkFrames = opts.chunkFrames || 1600; // 100ms @ 16kHz
    this.buffer = new Float32Array(this.chunkFrames);
    this.writeIndex = 0;
    this.srcOffset = 0;
  }

  process(inputs) {
    const input = inputs[0];
    if (!input || input.length === 0 || !input[0]) {
      return true;
    }

    const ch0 = input[0];
    const ratio = sampleRate / this.targetRate;

    if (Math.abs(ratio - 1.0) < 1e-4) {
      for (let i = 0; i < ch0.length; i++) {
        this.pushSample(ch0[i]);
      }
    } else {
      // Linear interpolation downsampler from AudioContext sampleRate (e.g. 48kHz / 44.1kHz / 24kHz) -> 16kHz
      while (this.srcOffset < ch0.length) {
        const idx = Math.floor(this.srcOffset);
        const frac = this.srcOffset - idx;
        const s0 = ch0[idx];
        const s1 = idx + 1 < ch0.length ? ch0[idx + 1] : s0;
        this.pushSample(s0 + (s1 - s0) * frac);
        this.srcOffset += ratio;
      }
      this.srcOffset -= ch0.length;
    }

    return true;
  }

  pushSample(sample) {
    this.buffer[this.writeIndex++] = sample;
    if (this.writeIndex >= this.chunkFrames) {
      let sumSq = 0;
      let peak = 0;
      for (let i = 0; i < this.chunkFrames; i++) {
        const v = this.buffer[i];
        const av = Math.abs(v);
        if (av > peak) peak = av;
        sumSq += v * v;
      }
      const rms = Math.sqrt(sumSq / this.chunkFrames);
      const out = this.buffer;
      this.buffer = new Float32Array(this.chunkFrames);
      this.writeIndex = 0;
      this.port.postMessage({ samples: out, rms, peak }, [out.buffer]);
    }
  }
}

registerProcessor('navi-pcm-tap', NaviPcmTapProcessor);
