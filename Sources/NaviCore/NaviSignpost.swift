import os

/// Instruments 量測點（Points of Interest / os_signpost）。在 Instruments 裏選 `org.noadiah.navi.open` 子系統即可看到：
/// - `lookup`：背景候選查詢；`predict`：上屏聯想；`record`：選詞記憶
/// - `commit`：主線程上屏（應只剩送出文字）；`stripUpdate`：候選列套用新資料
/// 未在 Instruments 錄製時開銷可忽略。
public enum NaviSignpost {
    public static let signposter = OSSignposter(subsystem: "org.noadiah.navi.open", category: .pointsOfInterest)

    @inline(__always)
    public static func measure<T>(_ name: StaticString, _ body: () throws -> T) rethrows -> T {
        let state = signposter.beginInterval(name, id: signposter.makeSignpostID())
        defer { signposter.endInterval(name, state) }
        return try body()
    }
}
