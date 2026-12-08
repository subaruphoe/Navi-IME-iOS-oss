import Foundation
import NaviCore
import NaviLexiconData

func printHelp() {
    print("""
    用法：swift run --scratch-path /tmp/navi-spm-build navi-cli [選項] [輸入串...]
    （不傳輸入串則進入互動模式，可輸入 :help 查看即時切換指令）

    正字法選項：
      --preset <name>       套用正字法預設：common（通用吳語）/ dict（上海話大詞典）/ missionary（傳教士）
      --var <tag>=<寫法>    單獨覆寫某組虛詞寫法（可多次指定，可省大括號，如 --var leq/laq=辣 --var geq=搿）
      --list-vars           列出詞庫所有可自訂的正字法組與候選寫法

    聲調選項：
      --tone                開啟「聲調撳鈕」（停用非自成音節 mh-/nh-/lh-，支援 ´ 或 ^ 標陰平，如 miau^）
      --strict-tone         開啟「聲調撳鈕＋強制打聲調」（純陰平字詞必須標 ´ 或 ^）

    方案、口音與其他選項：
      --wugniu|--yahwe|--qian   拼音方案：吳語學堂（預設）/ 吳語協會式 / 錢乃榮
      --new|--middle            口音預設：新派（預設）/ 中派
      --sharp / --fuzzy         分尖團 / 不分尖團（預設不分尖團）
      --t9                      九鍵（T9）模式
      --mandarin                普通話「海派雙軌」模式
      --wu-reading              普通話模式下顯示上海話讀音標註
      --english                 啟用輕量高置信英語識別（預設已隨兩模式啟用）
      --ctx <上文>              指定前文語境（如 --ctx 喫脫 leq）
      --simp                    簡體輸出
      --no-mandarin             關閉普通話混打
      --limit <N>               候選顯示數量（預設 12）
      -h, --help                顯示本說明
    """)
}

guard let url = NaviLexiconData.databaseURL else {
    fputs("navi.sqlite not found in bundle\n", stderr)
    exit(1)
}

let fwGroups = FunctionWordGroup.load(databaseURL: url)

func parsePreset(_ raw: String) -> OrthographyPreset? {
    switch raw.lowercased() {
    case "common", "通用", "通用吳語", "通用吴语":
        return .common
    case "dict", "dictionary", "大詞典", "上海話大詞典", "上海话大词典":
        return .dictionary
    case "missionary", "傳教士", "传教士":
        return .missionary
    default:
        return nil
    }
}

func resolveGroupID(_ rawTag: String, groups: [FunctionWordGroup]) -> String? {
    let trimmed = rawTag.trimmingCharacters(in: .whitespaces)
    if let exact = groups.first(where: { $0.id == trimmed }) {
        return exact.id
    }
    let braced = trimmed.hasPrefix("{") ? trimmed : "{\(trimmed)}"
    if let exactBraced = groups.first(where: { $0.id == braced }) {
        return exactBraced.id
    }
    if let prefixMatch = groups.first(where: { $0.id.hasPrefix(braced) }) {
        return prefixMatch.id
    }
    return nil
}

func applyVariantOverride(_ spec: String, into options: inout EngineOptions, groups: [FunctionWordGroup]) {
    let parts = spec.split(separator: "=", maxSplits: 1).map(String.init)
    guard parts.count == 2 else {
        fputs("無效的 --var 格式（應為 tag=寫法）：\(spec)\n", stderr)
        return
    }
    guard let gid = resolveGroupID(parts[0], groups: groups),
          let group = groups.first(where: { $0.id == gid }) else {
        fputs("找不到正字法組：\(parts[0])（可用 --list-vars 查看）\n", stderr)
        return
    }
    let value = parts[1].trimmingCharacters(in: .whitespaces)
    if !group.variants.contains(value) {
        fputs("警告：『\(value)』不在 \(gid) 候選 \(group.variants) 中，仍嘗試套用\n", stderr)
    }
    options.preferredVariants[gid] = value
}

func printVariantGroups(_ groups: [FunctionWordGroup], current: [String: String]) {
    for g in groups {
        let active = current[g.id] ?? g.variants.first ?? ""
        let formatted = g.variants.map { $0 == active ? "[\($0)]" : $0 }.joined(separator: " / ")
        print("  \(g.id)（\(g.category)）：\(formatted)")
    }
}

var options = EngineOptions()
options.preferredVariants = OrthographyPreset.common.selections(for: fwGroups)
var inputs: [String] = []
var composingContext: String?
var limit = 12
var listVarsOnly = false

var args = Array(CommandLine.arguments.dropFirst())
var idx = 0
while idx < args.count {
    let arg = args[idx]
    switch arg {
    case "-h", "--help":
        printHelp()
        exit(0)
    case "--list-vars":
        listVarsOnly = true
    case "--preset":
        idx += 1
        guard idx < args.count, let preset = parsePreset(args[idx]) else {
            fputs("--preset 需要 common / dict / missionary\n", stderr)
            exit(1)
        }
        options.preferredVariants = preset.selections(for: fwGroups)
    case "--var":
        idx += 1
        guard idx < args.count else {
            fputs("--var 需要 <tag>=<寫法>\n", stderr)
            exit(1)
        }
        applyVariantOverride(args[idx], into: &options, groups: fwGroups)
    case "--tone":
        options.toneKeyEnabled = true
    case "--strict-tone":
        options.toneKeyEnabled = true
        options.strictToneInput = true
    case "--wugniu":
        options.scheme = .wugniu
    case "--yahwe":
        options.scheme = .yahwe
    case "--qian":
        options.scheme = .qianNairong
    case "--scheme":
        idx += 1
        guard idx < args.count else { exit(1) }
        switch args[idx].lowercased() {
        case "wugniu": options.scheme = .wugniu
        case "yahwe": options.scheme = .yahwe
        case "qian", "qiannairong": options.scheme = .qianNairong
        default:
            fputs("未知方案：\(args[idx])\n", stderr)
            exit(1)
        }
    case "--new":
        options.accent = .newStyle
    case "--middle":
        options.accent = .middleStyle
    case "--accent":
        idx += 1
        guard idx < args.count else { exit(1) }
        switch args[idx].lowercased() {
        case "new", "newstyle": options.accent = .newStyle
        case "middle", "middlestyle": options.accent = .middleStyle
        default:
            fputs("未知口音：\(args[idx])\n", stderr)
            exit(1)
        }
    case "--sharp":
        options.distinguishesTsiedoe = true
    case "--fuzzy":
        options.mergesTsiedoe = true
    case "--t9":
        options.letterLayout = .t9
    case "--dvorak":
        options.letterLayout = .dvorak
    case "--qwerty":
        options.letterLayout = .qwerty
    case "--ctx":
        idx += 1
        guard idx < args.count else { exit(1) }
        composingContext = args[idx]
    case "--limit":
        idx += 1
        if idx < args.count, let n = Int(args[idx]), n > 0 {
            limit = n
        }
    case "--simp":
        options.script = .simplified
    case "--mandarin":
        options.isMandarinMode = true
    case "--wu-reading":
        options.showWuReadingInMandarin = true
    case "--english":
        break
    case "--no-mandarin":
        options.allowsMandarinPinyin = false
    default:
        if arg.hasPrefix("--preset=") {
            let val = String(arg.dropFirst("--preset=".count))
            guard let preset = parsePreset(val) else {
                fputs("未知預設：\(val)\n", stderr)
                exit(1)
            }
            options.preferredVariants = preset.selections(for: fwGroups)
        } else if arg.hasPrefix("--var=") {
            applyVariantOverride(String(arg.dropFirst("--var=".count)), into: &options, groups: fwGroups)
        } else if arg.hasPrefix("--ctx=") {
            composingContext = String(arg.dropFirst("--ctx=".count))
        } else {
            inputs.append(arg)
        }
    }
    idx += 1
}

if listVarsOnly {
    printVariantGroups(fwGroups, current: options.preferredVariants)
    if inputs.isEmpty { exit(0) }
}

let engine: NaviLexiconEngine
do {
    let t0 = Date()
    engine = try NaviLexiconEngine(
        databaseURL: url,
        t9DatabaseURL: NaviLexiconData.t9DatabaseURL,
        options: options
    )
    let matchedPreset = OrthographyPreset.matching(engine.options.preferredVariants, groups: fwGroups)
    let toneDesc = engine.options.usesStrictToneInput ? "強制聲調" : (engine.options.toneKeyEnabled ? "聲調開啟" : "聲調關閉")
    let modeDesc = engine.options.isMandarinMode ? "普通話" : "上海話"
    fputs(
        String(
            format: "loaded in %.0f ms | 模式=%@ | 方案=%@ | 正字法=%@ | %@ | %d syllables\n",
            Date().timeIntervalSince(t0) * 1000,
            modeDesc,
            engine.options.scheme.rawValue,
            matchedPreset.title,
            toneDesc,
            engine.syllabifier.syllables.count
        ),
        stderr
    )
} catch {
    fputs("\(error)\n", stderr)
    exit(1)
}

@MainActor
func normalizeToneShorthand(_ raw: String) -> String {
    guard engine.options.toneKeyEnabled, raw.contains("^") else { return raw }
    return raw.replacingOccurrences(of: "^", with: "´")
}

@MainActor
func show(_ rawInput: String) {
    let input = normalizeToneShorthand(rawInput)
    let t0 = Date()
    let result = engine.lookupCandidates(
        input,
        limit: limit,
        touchSamples: [:],
        composingContext: composingContext
    )
    let candidates = result.candidates
    let ms = Date().timeIntervalSince(t0) * 1000
    let preedit = result.preedit ?? engine.preeditDisplay(for: input)
    let ctxLabel = composingContext.map { " (ctx: \($0))" } ?? ""
    print("▸ \(input)  [\(preedit)]\(ctxLabel)  \(String(format: "%.1f ms", ms))")
    for (i, c) in candidates.enumerated() {
        let tag: String
        switch c.kind {
        case .lexicon: tag = ""
        case .mandarin: tag = " 〔普〕"
        case .english: tag = " 〔EN〕"
        }
        let rest = c.matchedInput == input ? "" : "  (+\(input.dropFirst(c.matchedInput.count)))"
        let wuTag = c.wuReading.flatMap { $0.isEmpty ? nil : "  〔滬 \($0)〕" } ?? ""
        let comment = c.comment.map { "  — \($0)" } ?? ""
        print(String(format: "  %2d. ", i + 1) + "\(c.text)\(tag)  \(c.reading)\(wuTag)\(rest)\(comment)")
    }
}

@MainActor
func handleInteractiveCommand(_ line: String) -> Bool {
    guard line.hasPrefix(":") else { return false }
    let parts = line.dropFirst().split(separator: " ", maxSplits: 1).map(String.init)
    let cmd = parts.first?.lowercased() ?? ""
    let arg = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
    var opts = engine.options
    switch cmd {
    case "help", "h":
        print("  :preset <common|dict|missionary>  切換正字法預設")
        print("  :var <tag>=<寫法>                 覆寫單一正字法組（如 :var leq/laq=辣）")
        print("  :vars                             查看當前所有正字法設定")
        print("  :tone <on|off|strict>             開關聲調撳鈕／強制打聲調（可用 ^ 代替 ´）")
        print("  :scheme <wugniu|yahwe|qian>       切換拼音方案")
        print("  :accent <new|middle>              切換新派／中派口音")
        print("  :t9 <on|off>                      開關九鍵模式")
        print("  :mandarin [on|off]                切換普通話「海派雙軌」／上海話模式")
        print("  :wu-reading [on|off]              開關普通話候選列上海話讀音標註")
        print("  :ctx <上文>                       設定上文語境（留空清除）")
    case "vars":
        printVariantGroups(fwGroups, current: opts.preferredVariants)
    case "preset":
        if let p = parsePreset(arg) {
            opts.preferredVariants = p.selections(for: fwGroups)
            engine.options = opts
            print("  ✓ 已切換正字法預設：\(p.title)")
        } else {
            print("  ✗ 請輸入 common / dict / missionary")
        }
    case "var":
        applyVariantOverride(arg, into: &opts, groups: fwGroups)
        engine.options = opts
        print("  ✓ 已更新正字法：\(arg)")
    case "tone":
        switch arg.lowercased() {
        case "on", "1", "true":
            opts.toneKeyEnabled = true
            opts.strictToneInput = false
            engine.options = opts
            print("  ✓ 聲調撳鈕：開啟（非強制，可用 ´ 或 ^ 標陰平）")
        case "strict":
            opts.toneKeyEnabled = true
            opts.strictToneInput = true
            engine.options = opts
            print("  ✓ 聲調撳鈕：開啟＋強制打聲調")
        case "off", "0", "false":
            opts.toneKeyEnabled = false
            opts.strictToneInput = false
            engine.options = opts
            print("  ✓ 聲調撳鈕：關閉")
        default:
            print("  ✗ 用法：:tone on | off | strict")
        }
    case "scheme":
        switch arg.lowercased() {
        case "wugniu": opts.scheme = .wugniu; engine.options = opts; print("  ✓ 方案：吳語學堂")
        case "yahwe": opts.scheme = .yahwe; engine.options = opts; print("  ✓ 方案：吳語協會式")
        case "qian": opts.scheme = .qianNairong; engine.options = opts; print("  ✓ 方案：錢乃榮")
        default: print("  ✗ 用法：:scheme wugniu | yahwe | qian")
        }
    case "accent":
        switch arg.lowercased() {
        case "new", "newstyle": opts.accent = .newStyle; engine.options = opts; print("  ✓ 口音：新派")
        case "middle", "middlestyle": opts.accent = .middleStyle; engine.options = opts; print("  ✓ 口音：中派")
        default: print("  ✗ 用法：:accent new | middle")
        }
    case "t9":
        switch arg.lowercased() {
        case "on", "1", "true": opts.letterLayout = .t9; engine.options = opts; print("  ✓ 九鍵模式：開啟")
        case "off", "0", "false": opts.letterLayout = .qwerty; engine.options = opts; print("  ✓ 九鍵模式：關閉（26 鍵）")
        default: print("  ✗ 用法：:t9 on | off")
        }
    case "mandarin":
        switch arg.lowercased() {
        case "":
            opts.isMandarinMode.toggle()
            engine.options = opts
            print("  ✓ 模式：\(opts.isMandarinMode ? "普通話（海派雙軌）" : "上海話")")
        case "on", "1", "true":
            opts.isMandarinMode = true
            engine.options = opts
            print("  ✓ 模式：普通話（海派雙軌）")
        case "off", "0", "false":
            opts.isMandarinMode = false
            engine.options = opts
            print("  ✓ 模式：上海話")
        default:
            print("  ✗ 用法：:mandarin [on | off]")
        }
    case "wu-reading":
        switch arg.lowercased() {
        case "":
            opts.showWuReadingInMandarin.toggle()
            engine.options = opts
            print("  ✓ 普通話候選滬音標註：\(opts.showWuReadingInMandarin ? "開啟" : "關閉")")
        case "on", "1", "true":
            opts.showWuReadingInMandarin = true
            engine.options = opts
            print("  ✓ 普通話候選滬音標註：開啟")
        case "off", "0", "false":
            opts.showWuReadingInMandarin = false
            engine.options = opts
            print("  ✓ 普通話候選滬音標註：關閉")
        default:
            print("  ✗ 用法：:wu-reading [on | off]")
        }
    case "ctx":
        composingContext = arg.isEmpty ? nil : arg
        print("  ✓ 上文語境：\(composingContext ?? "（無）")")
    default:
        print("  ✗ 未知指令 :\(cmd)，輸入 :help 查看說明")
    }
    return true
}

if inputs.isEmpty {
    while let line = readLine() {
        let s = line.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { continue }
        if !handleInteractiveCommand(s) {
            show(s)
        }
    }
} else {
    inputs.forEach(show)
}

