import Foundation
import NaviCore

/// 定位宿主 App 與鍵盤擴展共用的單一詞庫 `navi.sqlite`。
public enum NaviLexiconData {
    public static let lexiconFrameworkBundleIdentifier = "org.noadiah.navi.open.lexicon"

    public static var databaseURL: URL? {
        // 1. 已載入的共享 NaviLexicon.framework（iOS 主 App 與鍵盤擴展共用同一實體檔案與核心唯讀 mmap 頁）
        if let fwBundle = Bundle(identifier: lexiconFrameworkBundleIdentifier),
           let url = fwBundle.url(forResource: "navi", withExtension: "sqlite") {
            return url
        }
        // 2. 直接按簽名 Bundle 階層定位 Frameworks/NaviLexicon.framework/navi.sqlite
        //    - 主 App：NaviApp.app/Frameworks/NaviLexicon.framework/navi.sqlite
        //    - 鍵盤擴展：NaviApp.app/PlugIns/NaviKeyboard.appex/../../Frameworks/NaviLexicon.framework/navi.sqlite
        let mainURL = Bundle.main.bundleURL
        let candidateFrameworkDirs: [URL] = [
            Bundle.main.privateFrameworksURL,
            mainURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Frameworks", isDirectory: true),
        ].compactMap { $0 }
        for dir in candidateFrameworkDirs {
            let sqliteURL = dir
                .appendingPathComponent("NaviLexicon.framework", isDirectory: true)
                .appendingPathComponent("navi.sqlite", isDirectory: false)
            if FileManager.default.fileExists(atPath: sqliteURL.path) {
                return sqliteURL
            }
        }
        if let mainResource = Bundle.main.url(forResource: "navi", withExtension: "sqlite") {
            return mainResource
        }
        #if os(macOS)
        if let envPath = ProcessInfo.processInfo.environment["NAVI_LEXICON_DB"], !envPath.isEmpty {
            let envURL = URL(fileURLWithPath: envPath)
            if FileManager.default.fileExists(atPath: envURL.path) {
                return envURL
            }
        }
        let devURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/navi.sqlite", isDirectory: false)
        if FileManager.default.fileExists(atPath: devURL.path) {
            return devURL
        }
        #endif
        return nil
    }

    /// 建立正式引擎；詞庫缺失或損壞時退回示例引擎，保證鍵盤可用。
    public static func makeEngine(options: EngineOptions = .load()) -> any InputEngine {
        if let url = databaseURL,
           let engine = try? NaviLexiconEngine(databaseURL: url, options: options, memory: UserMemoryStore()) {
            return engine
        }
        return SampleLexiconEngine()
    }

    /// 供主 App 啟動、打開「打字記憶」頁或導入／恢復舊版備份後調用：若記憶尚未完成詞庫級清洗，開啟唯讀詞庫執行一次性遷移並落盤。
    @discardableResult
    public static func migrateMemoryIfNeeded(_ store: UserMemoryStore = UserMemoryStore()) -> UserMemoryStore.Stats {
        store.reloadIfNeeded()
        guard store.needsLexiconMigration,
              let url = databaseURL,
              let engine = try? NaviLexiconEngine(databaseURL: url, options: .load(), memory: store) else {
            return store.stats()
        }
        return engine.migrateUpgradedMemoryIfNeeded()
    }
}
