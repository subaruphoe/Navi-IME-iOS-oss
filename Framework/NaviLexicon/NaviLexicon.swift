import Foundation

/// 宿主 App 與鍵盤擴展共用的唯讀詞庫框架（整包僅在 `NaviApp.app/Frameworks/NaviLexicon.framework` 存放單一 `navi.sqlite` 副本）。
public enum NaviLexicon {
    private final class BundleToken {}

    public static let bundle: Bundle = Bundle(for: BundleToken.self)

    public static var databaseURL: URL? {
        bundle.url(forResource: "navi", withExtension: "sqlite")
    }
}
