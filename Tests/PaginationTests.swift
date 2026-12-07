import Foundation

@main
struct PaginationTests {
    static func main() {
        let blocks: [(top: Double, bottom: Double)] = [(0, 91), (95, 180)]
        let pages = Pagination.pages(contentHeight: 180, viewport: 100,
                                     blocks: blocks, lines: [], limit: 10)
        assert(pages[0].end == 95, "must find narrow gaps, not just cell boundaries")
        assert(pages[1].start == 95 && pages[1].end == 180)
        let lines: [(top: Double, bottom: Double)] = [(0, 20), (25, 45), (50, 70), (75, 95), (100, 120)]
        let tall = Pagination.pages(contentHeight: 200, viewport: 90,
                                    blocks: [(0, 200)], lines: lines, limit: 10)
        assert(tall[0].end == 75, "tall blocks must fall back to text line boundaries")
        assert(tall.last!.end == 200)
        for i in 1..<tall.count { assert(tall[i - 1].end == tall[i].start) }
        let limited = Pagination.pages(contentHeight: 10000, viewport: 100,
                                       blocks: [], lines: [], limit: 2)
        assert(limited.count == 2 && limited.last!.end == 200)
        assert(Pagination.pages(contentHeight: 0, viewport: 100, blocks: [], lines: [], limit: 2).isEmpty)
        print("pagination tests passed")
    }
}
