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
    @State private var displayedResults: [LexiconEntry] = []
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

    nonisolated private static let lexiconEngine: NaviLexiconEngine? = NaviLexiconData.databaseURL.flatMap {
        try? NaviLexiconEngine(databaseURL: $0, t9DatabaseURL: NaviLexiconData.t9DatabaseURL)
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

    nonisolated private static let searchQueue = DispatchQueue(label: "org.noadiah.navi.open.lexiconBrowser", qos: .userInitiated)

    private struct SearchTaskID: Equatable, Sendable {
        let query: String
        let script: ScriptOutput
        let scheme: RomanizationScheme
        let distinguishesTsiedoe: Bool
        let checkedToneCoda: CheckedToneCoda
        let accent: AccentOptions
        let toneKeyEnabled: Bool
        let strictToneInput: Bool
    }

    private var searchTaskID: SearchTaskID {
        SearchTaskID(
            query: query,
            script: script,
            scheme: scheme,
            distinguishesTsiedoe: distinguishesTsiedoe,
            checkedToneCoda: checkedToneCoda,
            accent: currentAccent,
            toneKeyEnabled: toneKeyEnabled,
            strictToneInput: strictToneInput
        )
    }

    nonisolated private static func computeResults(for params: SearchTaskID, fallbackEntries: [LexiconEntry]) -> [LexiconEntry] {
        if let engine = Self.lexiconEngine {
            var opts = EngineOptions.load()
            opts.script = params.script
            opts.scheme = params.scheme
            opts.distinguishesTsiedoe = params.distinguishesTsiedoe
            opts.checkedToneCoda = params.checkedToneCoda
            opts.accent = params.accent
            opts.toneKeyEnabled = params.toneKeyEnabled
            opts.strictToneInput = params.strictToneInput
            engine.options = opts
            return engine.searchLexicon(params.query, limit: 150)
        }
        let entries = fallbackEntries.map { e in
            LexiconEntry(
                e.text,
                Wugniu.displayReading(
                    e.reading,
                    distinguishesTsiedoe: params.distinguishesTsiedoe,
                    accent: params.accent,
                    scheme: params.scheme,
                    checkedToneCoda: params.checkedToneCoda,
                    text: e.text
                ),
                e.frequency,
                comment: e.comment
            )
        }
        guard !params.query.isEmpty else { return entries }
        let q = params.query.lowercased()
        return entries.filter {
            $0.text.contains(params.query)
                || $0.reading.replacingOccurrences(of: " ", with: "").hasPrefix(q)
                || ($0.comment?.contains(params.query) ?? false)
        }
    }

    var body: some View {
        NavigationStack {
            List(displayedResults, id: \.self) { entry in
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
            .task(id: searchTaskID) {
                let params = searchTaskID
                let fallback = fallbackEngine.entries
                // 非空搜尋輸入防抖 180ms，避免連按三下九鍵組字期間每次 setMarkedText 都在宿主主線程觸發 150 列 List 重排阻塞觸控轉發
                if !params.query.isEmpty {
                    try? await Task.sleep(for: .milliseconds(180))
                    guard !Task.isCancelled else { return }
                }
                let fetched = await withCheckedContinuation { continuation in
                    Self.searchQueue.async {
                        continuation.resume(returning: Self.computeResults(for: params, fallbackEntries: fallback))
                    }
                }
                guard !Task.isCancelled else { return }
                if displayedResults != fetched {
                    displayedResults = fetched
                }
            }
        }
    }
}
