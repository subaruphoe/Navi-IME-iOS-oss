import Foundation

/// 以「成本」（如詞條數）而非鍵數限制大小的快取。
///
/// 鍵盤擴展的記憶體上限約 170MB（iPhone 實測 per-process-limit 於 177MB 被殺），
/// 若只按鍵數上限（例如 4096 個鍵），單音節查詢每鍵可帶數百條詞條，長時間打字後快取會膨脹到上百 MB，
/// 展開候選面板（多查 300 條）時即越過上限、鍵盤消失。按總成本計，超出預算就整體清空（與原策略一致，簡單且無額外簿記）。
struct CostBoundedCache<Value> {
    private var storage: [String: (value: Value, cost: Int)] = [:]
    private(set) var totalCost = 0
    let budget: Int

    init(budget: Int) {
        self.budget = budget
    }

    var count: Int { storage.count }

    subscript(key: String) -> Value? {
        storage[key]?.value
    }

    mutating func set(_ value: Value, forKey key: String, cost: Int) {
        let cost = max(1, cost)
        if let old = storage.removeValue(forKey: key) {
            totalCost -= old.cost
        }
        if totalCost + cost > budget {
            storage.removeAll()
            totalCost = 0
        }
        storage[key] = (value, cost)
        totalCost += cost
    }

    mutating func removeAll() {
        storage.removeAll()
        totalCost = 0
    }
}
