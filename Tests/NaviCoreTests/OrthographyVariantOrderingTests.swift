import Testing
@testable import NaviAppUI

struct OrthographyVariantOrderingTests {
    @Test func relatedVariantsAreAdjacentAndDefaultRemainsFirst() {
        let words = ["扗許", "勒海", "垃壗", "勒壗", "在許", "來海"]
        let variants = words.map { (canonical: $0, display: $0) }
        let result = OrthographyVariantOrdering.grouped(variants).map(\.canonical)
        #expect(result == ["扗許", "在許", "勒海", "勒壗", "垃壗", "來海"])
        #expect(result.first == words.first)
        #expect(Set(result) == Set(words))
    }

    @Test func unrelatedVariantsKeepOriginalOrder() {
        let words = ["伐", "𠲎", "否"]
        let result = OrthographyVariantOrdering.grouped(words.map { (canonical: $0, display: $0) })
        #expect(result.map(\.canonical) == words)
        #expect(OrthographyVariantOrdering.grouped([]).isEmpty)
    }

    @Test func groupingUsesVisibleScriptWithoutChangingCanonicalValues() {
        let variants = [
            (canonical: "扗居", display: "扗居"),
            (canonical: "勒該", display: "勒该"),
            (canonical: "扗該", display: "扗该"),
            (canonical: "垃垓", display: "垃垓"),
        ]
        let result = OrthographyVariantOrdering.grouped(variants)
        #expect(result.map(\.canonical) == ["扗居", "扗該", "勒該", "垃垓"])
    }
}
