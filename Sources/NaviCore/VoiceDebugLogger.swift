import Foundation

/// App Group 跨進程語音輸入除錯日誌（供 `NaviKeyboard` 鍵盤擴展寫入、`NaviApp` 設定頁即時檢視與複製）。
/// - 平時正常打字期間零呼叫、零 I/O；僅在觸發語音輸入會話時記錄時間戳與關鍵狀態。
public enum VoiceDebugLogger {
    private static let queue = DispatchQueue(label: "org.noadiah.navi.open.voice-debug-log", qos: .utility)
    private static let maxBytes = 64 * 1024

    public static func logFileURL() -> URL {
        VoiceModelManager.defaultRootDirectoryURL().appendingPathComponent("voice_debug.log")
    }

    public static func log(_ tag: String, _ message: String) {
        let now = Date()
        queue.async {
            let fmt = DateFormatter()
            fmt.dateFormat = "HH:mm:ss.SSS"
            let ts = fmt.string(from: now)
            let line = "\(ts) [\(tag)] \(message)\n"
            let url = logFileURL()
            let fm = FileManager.default
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

            if let existing = try? Data(contentsOf: url) {
                var combined = existing
                combined.append(Data(line.utf8))
                if combined.count > maxBytes {
                    let dropCount = combined.count - (maxBytes * 3 / 4)
                    var slice = combined.dropFirst(dropCount)
                    if let nl = slice.firstIndex(of: UInt8(ascii: "\n")) {
                        slice = slice.dropFirst(slice.distance(from: slice.startIndex, to: nl) + 1)
                    }
                    combined = Data(slice)
                }
                try? combined.write(to: url, options: .atomic)
            } else {
                try? Data(line.utf8).write(to: url, options: .atomic)
            }
        }
    }

    public static func readLog() -> String {
        let url = logFileURL()
        guard let data = try? Data(contentsOf: url),
              let str = String(data: data, encoding: .utf8),
              !str.isEmpty else {
            return "（尚無語音除錯記錄 — 請扗鍵盤長按觸發一次語音輸入後回來查看）"
        }
        return str
    }

    public static func clear() {
        let url = logFileURL()
        queue.async {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// 讀取當前進程物理記憶體佔用（MB），便於觀測鍵盤擴展 177MB 上限。
    public static func currentPhysicalFootprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size) / 4
        let kr: kern_return_t = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return -1 }
        return Double(info.phys_footprint) / (1024.0 * 1024.0)
    }
}
