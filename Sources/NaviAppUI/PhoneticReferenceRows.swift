import NaviCore

/// 參考表按原始次序排版；較長的複合聲母跨兩欄，其餘每格一欄。
enum PhoneticReferenceRows {
    struct Cell {
        let index: Int
        let entry: PhoneticReferenceEntry
        let span: Int
    }

    static func make(_ entries: [PhoneticReferenceEntry], scheme: RomanizationScheme, columns: Int) -> [[Cell]] {
        guard columns > 0 else { return [] }
        var rows: [[Cell]] = []
        var current: [Cell] = []
        var used = 0
        for (index, entry) in entries.enumerated() {
            let span = min(columns, entry.spelling(for: scheme).contains(" / ") ? 2 : 1)
            if used + span > columns, !current.isEmpty {
                rows.append(current)
                current = []
                used = 0
            }
            current.append(Cell(index: index, entry: entry, span: span))
            used += span
            if used == columns {
                rows.append(current)
                current = []
                used = 0
            }
        }
        if !current.isEmpty { rows.append(current) }
        return rows
    }
}
