import Foundation
import NaviCore
import NaviLexiconData

// 終端機試打：
//   swift run navi-cli nonhau zaonheghegho sanchi xihuan
//   swift run navi-cli --simp --fuzzy siau
//   swift run navi-cli --t9 666428
//   swift run navi-cli          （互動模式，逐行輸入）

var options = EngineOptions()
var inputs: [String] = []
for arg in CommandLine.arguments.dropFirst() {
    switch arg {
    case "--simp": options.script = .simplified
    case "--fuzzy": options.mergesTsiedoe = true
    case "--no-mandarin": options.allowsMandarinPinyin = false
    case "--t9": options.letterLayout = .t9
    default: inputs.append(arg)
    }
}

guard let url = NaviLexiconData.databaseURL else {
    fputs("navi.sqlite not found in bundle\n", stderr)
    exit(1)
}

let engine: NaviLexiconEngine
do {
    let t0 = Date()
    engine = try NaviLexiconEngine(databaseURL: url, t9DatabaseURL: NaviLexiconData.t9DatabaseURL, options: options)
    fputs(String(format: "loaded in %.0f ms, %d syllables\n", Date().timeIntervalSince(t0) * 1000, engine.syllabifier.syllables.count), stderr)
} catch {
    fputs("\(error)\n", stderr)
    exit(1)
}

func show(_ input: String) {
    let t0 = Date()
    let result = engine.lookup(input, limit: 12)
    let candidates = result.candidates
    let ms = Date().timeIntervalSince(t0) * 1000
    print("▸ \(input)  [\(result.preedit ?? engine.preeditDisplay(for: input))]  \(String(format: "%.1f ms", ms))")
    for (i, c) in candidates.enumerated() {
        let tag: String
        switch c.kind {
        case .lexicon: tag = ""
        case .mandarin: tag = " 〔普〕"
        }
        let rest = c.matchedInput == input ? "" : "  (+\(input.dropFirst(c.matchedInput.count)))"
        let comment = c.comment.map { "  — \($0)" } ?? ""
        print(String(format: "  %2d. ", i + 1) + "\(c.text)\(tag)  \(c.reading)\(rest)\(comment)")
    }
}

if inputs.isEmpty {
    while let line = readLine() {
        let s = line.trimmingCharacters(in: .whitespaces)
        if !s.isEmpty { show(s) }
    }
} else {
    inputs.forEach(show)
}
