import Foundation

/// 同一讀音的寫法按共用字靠攏；首項固定為詞庫預設，同分維持原先順序。
enum OrthographyVariantOrdering {
    static func grouped(_ variants: [(canonical: String, display: String)]) -> [(canonical: String, display: String)] {
        guard let first = variants.first else { return [] }
        var result = [first]
        var remaining = Array(variants.dropFirst())
        while !remaining.isEmpty {
            let previous = Set(result.last!.display)
            var best = 0
            var bestOverlap = -1
            for (index, variant) in remaining.enumerated() {
                let overlap = previous.intersection(Set(variant.display)).count
                if overlap > bestOverlap {
                    best = index
                    bestOverlap = overlap
                }
            }
            result.append(remaining.remove(at: best))
        }
        return result
    }
}
