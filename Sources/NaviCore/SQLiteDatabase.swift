import Foundation
import SQLite3

/// 極簡只讀 SQLite 封裝（系統自帶 libsqlite3，無第三方依賴）。
final class SQLiteDatabase {
    enum Error: Swift.Error, CustomStringConvertible {
        case open(String)
        case prepare(String, sql: String)

        var description: String {
            switch self {
            case .open(let m): "SQLite open failed: \(m)"
            case .prepare(let m, let sql): "SQLite prepare failed: \(m)\n\(sql)"
            }
        }
    }

    private var handle: OpaquePointer?
    private var statements: [String: OpaquePointer] = [:]

    /// 以 immutable 只讀方式打開（bundle 內資源不可寫，也不需要鎖）。
    init(readOnly url: URL) throws {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "immutable", value: "1")]
        let uri = components?.url?.absoluteString ?? url.absoluteString
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(uri, &handle, flags, nil) == SQLITE_OK else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            sqlite3_close(handle)
            throw Error.open(message)
        }
        // 啟用記憶體映射 I/O（64MB 覆蓋整個只讀 bundle 詞庫，屬 clean file-backed 不計入 iOS Jetsam dirty footprint），
        // Page Cache 控在 2MB（避免鍵盤擴展佔用 20MB+ 匿名頁快取而在展開面板時觸及 177MB 上限）
        sqlite3_exec(handle, "PRAGMA mmap_size = 67108864; PRAGMA temp_store = MEMORY; PRAGMA cache_size = -2048;", nil, nil, nil)
    }

    deinit {
        for stmt in statements.values { sqlite3_finalize(stmt) }
        sqlite3_close(handle)
    }

    enum Value {
        case text(String)
        case int(Int)
        case int64(Int64)
    }

    struct Row {
        let stmt: OpaquePointer

        func string(_ i: Int32) -> String {
            guard let c = sqlite3_column_text(stmt, i) else { return "" }
            let byteCount = Int(sqlite3_column_bytes(stmt, i))
            guard byteCount > 0 else { return "" }
            return String(decoding: UnsafeBufferPointer(start: c, count: byteCount), as: UTF8.self)
        }

        func optionalString(_ i: Int32) -> String? {
            sqlite3_column_type(stmt, i) == SQLITE_NULL ? nil : string(i)
        }

        func int(_ i: Int32) -> Int { Int(sqlite3_column_int64(stmt, i)) }

        func optionalInt(_ i: Int32) -> Int? {
            sqlite3_column_type(stmt, i) == SQLITE_NULL ? nil : int(i)
        }

        /// 將 `build_navi_t9.py` 編碼的 2-byte 大端音節 ID 序列零拷貝解碼為空白分隔讀音字串。
        func decodeSyllables(_ i: Int32, vocab: [String]) -> (reading: String, count: Int) {
            guard let ptr = sqlite3_column_blob(stmt, i) else { return ("", 0) }
            let byteCount = Int(sqlite3_column_bytes(stmt, i))
            let sylCount = byteCount >> 1
            guard sylCount > 0 else { return ("", 0) }
            let bytes = ptr.assumingMemoryBound(to: UInt8.self)
            if sylCount == 1 {
                let id = (Int(bytes[0]) << 8) | Int(bytes[1])
                return (id < vocab.count ? vocab[id] : "", 1)
            }
            var out = ""
            out.reserveCapacity(sylCount * 4)
            for idx in 0..<sylCount {
                if idx > 0 { out.append(" ") }
                let id = (Int(bytes[idx * 2]) << 8) | Int(bytes[idx * 2 + 1])
                if id < vocab.count {
                    out += vocab[id]
                }
            }
            return (out, sylCount)
        }
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// 執行查詢並逐行回調。語句會被快取重用。
    /// 釋放此連線的頁快取等可回收記憶體。
    func releaseMemory() {
        sqlite3_db_release_memory(handle)
    }

    func query(_ sql: String, _ params: [Value] = [], _ body: (Row) -> Void) throws {
        let stmt: OpaquePointer
        if let cached = statements[sql] {
            stmt = cached
        } else {
            var s: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &s, nil) == SQLITE_OK, let s else {
                throw Error.prepare(String(cString: sqlite3_errmsg(handle)), sql: sql)
            }
            statements[sql] = s
            stmt = s
        }
        defer {
            sqlite3_reset(stmt)
            sqlite3_clear_bindings(stmt)
        }
        for (i, p) in params.enumerated() {
            let idx = Int32(i + 1)
            switch p {
            case .text(let t): sqlite3_bind_text(stmt, idx, t, -1, Self.transient)
            case .int(let v): sqlite3_bind_int64(stmt, idx, Int64(v))
            case .int64(let v): sqlite3_bind_int64(stmt, idx, v)
            }
        }
        while sqlite3_step(stmt) == SQLITE_ROW {
            body(Row(stmt: stmt))
        }
    }
}

