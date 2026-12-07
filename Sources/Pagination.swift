import Foundation

enum Pagination {
    static func pages(contentHeight: Int, viewport: Int,
                      blocks: [(top: Double, bottom: Double)],
                      lines: [(top: Double, bottom: Double)],
                      limit: Int) -> [(start: Int, end: Int)] {
        guard contentHeight > 0, viewport > 0, limit > 0 else { return [] }
        var pages: [(start: Int, end: Int)] = []
        var cursor = 0
        while cursor < contentHeight && pages.count < limit {
            let desired = min(cursor + viewport, contentHeight)
            var end = desired
            if desired < contentHeight {
                let minimum = cursor + max(1, viewport / 2)
                func safe(_ rects: [(top: Double, bottom: Double)]) -> Int? {
                    for y in stride(from: desired, through: minimum, by: -1) {
                        if !rects.contains(where: { Double(y) > $0.top && Double(y) < $0.bottom }) {
                            return y
                        }
                    }
                    return nil
                }
                end = safe(blocks) ?? safe(lines) ?? desired
            }
            pages.append((cursor, end))
            cursor = end
        }
        return pages
    }
}
