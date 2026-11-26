import NaviCore
import NaviKeyboardUI
import NaviLexiconData
import SwiftUI

struct TryoutView: View {
    var script: ScriptOutput = .traditional
    @State private var text = ""
    @FocusState private var focused: Bool

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: script)
    }

    private var pageBackground: Color {
        #if canImport(UIKit)
        Color(uiColor: .systemGroupedBackground)
        #else
        Color.primary.opacity(0.04)
        #endif
    }

    private var editorBackground: Color {
        #if canImport(UIKit)
        Color(uiColor: .secondarySystemGroupedBackground)
        #else
        Color.primary.opacity(0.06)
        #endif
    }

    var body: some View {
        VStack(spacing: 16) {
            TextEditor(text: $text)
                .focused($focused)
                .scrollContentBackground(.hidden)
                .padding(12)
                .background(editorBackground, in: .rect(cornerRadius: 24, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text(t("試試隨便打打字..."))
                            .foregroundStyle(.secondary)
                            .padding(20)
                            .allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: 820)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(pageBackground)
        .navigationTitle(t("試打"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear {
            focused = true
        }
    }
}

struct LexiconBrowserView: View {
    var script: ScriptOutput = .traditional
    @State private var query = ""
    @AppStorage(NaviSettingsKey.scheme, store: NaviSettingsStore.defaults)
    private var scheme: RomanizationScheme = .wugniu
    @AppStorage(NaviSettingsKey.distinguishesTsiedoe, store: NaviSettingsStore.defaults)
    private var distinguishesTsiedoe = false
    @AppStorage(NaviSettingsKey.accentIeI, store: NaviSettingsStore.defaults)
    private var accentIeI = true
    @AppStorage(NaviSettingsKey.accentAehAh, store: NaviSettingsStore.defaults)
    private var accentAehAh = true
    @AppStorage(NaviSettingsKey.accentAeE, store: NaviSettingsStore.defaults)
    private var accentAeE = true
    @AppStorage(NaviSettingsKey.accentYuY, store: NaviSettingsStore.defaults)
    private var accentYuY = true
    @AppStorage(NaviSettingsKey.accentAonAn, store: NaviSettingsStore.defaults)
    private var accentAonAn = true
    @AppStorage(NaviSettingsKey.accentIuhIoh, store: NaviSettingsStore.defaults)
    private var accentIuhIoh = true
    @AppStorage(NaviSettingsKey.accentIaqIq, store: NaviSettingsStore.defaults)
    private var accentIaqIq: Bool?
    @AppStorage(NaviSettingsKey.accentAhEh, store: NaviSettingsStore.defaults)
    private var accentAhEh = true
    @AppStorage(NaviSettingsKey.accentZhiJi, store: NaviSettingsStore.defaults)
    private var accentZhiJi = true
    @AppStorage(NaviSettingsKey.accentUoeOe, store: NaviSettingsStore.defaults)
    private var accentUoeOe = true
    @AppStorage(NaviSettingsKey.accentZaonLaon, store: NaviSettingsStore.defaults)
    private var accentZaonLaon = false
    @AppStorage(NaviSettingsKey.accentZiaYa, store: NaviSettingsStore.defaults)
    private var accentZiaYa = false
    @AppStorage(NaviSettingsKey.accentSuzhouOeE, store: NaviSettingsStore.defaults)
    private var accentSuzhouOeE: Bool?
    @AppStorage(NaviSettingsKey.accentLabialVW, store: NaviSettingsStore.defaults)
    private var accentLabialVW = false
    @AppStorage(NaviSettingsKey.checkedToneCoda, store: NaviSettingsStore.defaults)
    private var checkedToneCoda: CheckedToneCoda = .followScheme
    @AppStorage(NaviSettingsKey.qianOuAu, store: NaviSettingsStore.defaults)
    private var qianOuAu = false
    @AppStorage(NaviSettingsKey.qianShZ, store: NaviSettingsStore.defaults)
    private var qianShZ = false
    @AppStorage(NaviSettingsKey.qianVFh, store: NaviSettingsStore.defaults)
    private var qianVFh = true
    @AppStorage(NaviSettingsKey.toneKeyEnabled, store: NaviSettingsStore.defaults)
    private var toneKeyEnabled = false
    @AppStorage(NaviSettingsKey.strictToneInput, store: NaviSettingsStore.defaults)
    private var strictToneInput = false

    private static let lexiconEngine: NaviLexiconEngine? = NaviLexiconData.databaseURL.flatMap {
        try? NaviLexiconEngine(databaseURL: $0)
    }
    private let fallbackEngine = SampleLexiconEngine()

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: script)
    }

    private var currentAccent: AccentOptions {
        AccentOptions(
            mergesIeI: accentIeI,
            mergesAehAh: accentAehAh,
            mergesAonAn: accentAonAn,
            mergesIuhIoh: accentIuhIoh,
            mergesIaqIq: accentIaqIq ?? AccentOptions.load().mergesIaqIq,
            mergesAhEh: accentAhEh,
            mergesZhiJi: accentZhiJi,
            mergesUoeOe: accentUoeOe,
            mergesAeE: accentAeE,
            mergesYuY: accentYuY,
            mergesZaonLaon: accentZaonLaon,
            mergesZiaYa: accentZiaYa,
            suzhouOeE: accentSuzhouOeE ?? AccentOptions.load().suzhouOeE,
            labialVW: accentLabialVW,
            qianOuAu: qianOuAu,
            qianShZ: qianShZ,
            qianVFh: qianVFh
        )
    }

    private var results: [LexiconEntry] {
        let accent = currentAccent
        if let engine = Self.lexiconEngine {
            var opts = EngineOptions.load()
            opts.script = script
            opts.scheme = scheme
            opts.distinguishesTsiedoe = distinguishesTsiedoe
            opts.checkedToneCoda = checkedToneCoda
            opts.accent = accent
            opts.toneKeyEnabled = toneKeyEnabled
            opts.strictToneInput = strictToneInput
            engine.options = opts
            return engine.searchLexicon(query, limit: 150)
        }
        let entries = fallbackEngine.entries.map { e in
            LexiconEntry(
                e.text,
                Wugniu.displayReading(e.reading, distinguishesTsiedoe: distinguishesTsiedoe, accent: accent, scheme: scheme, checkedToneCoda: checkedToneCoda, text: e.text),
                e.frequency,
                comment: e.comment
            )
        }
        guard !query.isEmpty else { return entries }
        let q = query.lowercased()
        return entries.filter {
            $0.text.contains(query) || $0.reading.replacingOccurrences(of: " ", with: "").hasPrefix(q)
                || ($0.comment?.contains(query) ?? false)
        }
    }

    var body: some View {
        NavigationStack {
            List(results, id: \.self) { entry in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.text).font(.title3)
                        Text(entry.reading).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let comment = entry.comment {
                        Text(comment).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(t("詞庫"))
            .searchable(text: $query, prompt: t("漢字、拼音或釋義"))
        }
    }
}
