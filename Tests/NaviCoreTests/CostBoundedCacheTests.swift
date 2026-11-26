import Testing
@testable import NaviCore

struct CostBoundedCacheTests {
    @Test func clearsWhenBudgetExceeded() {
        var cache = CostBoundedCache<[Int]>(budget: 10)
        cache.set([1, 2, 3], forKey: "a", cost: 3)
        cache.set([4, 5, 6], forKey: "b", cost: 3)
        #expect(cache.totalCost == 6)
        cache.set([7], forKey: "a", cost: 1)   // 覆蓋同鍵：扣回舊成本
        #expect(cache.totalCost == 4)
        cache.set(Array(0..<8), forKey: "c", cost: 8)  // 4 + 8 > 10：先清空再存入
        #expect(cache["a"] == nil)
        #expect(cache["b"] == nil)
        #expect(cache["c"]?.count == 8)
        #expect(cache.totalCost == 8)
        cache.removeAll()
        #expect(cache.count == 0 && cache.totalCost == 0)
    }
}
