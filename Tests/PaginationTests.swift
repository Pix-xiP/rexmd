import XCTest
@testable import rexmd

final class PaginationTests: XCTestCase {
    func testFindsNarrowBlockGaps() {
        let blocks: [(top: Double, bottom: Double)] = [(0, 91), (95, 180)]
        let pages = Pagination.pages(contentHeight: 180, viewport: 100,
                                     blocks: blocks, lines: [], limit: 10)
        XCTAssertEqual(pages.map(\.start), [0, 95])
        XCTAssertEqual(pages.map(\.end), [95, 180])
    }

    func testTallBlocksFallBackToLineBoundaries() {
        let lines: [(top: Double, bottom: Double)] = [(0, 20), (25, 45), (50, 70), (75, 95), (100, 120)]
        let pages = Pagination.pages(contentHeight: 200, viewport: 90,
                                     blocks: [(0, 200)], lines: lines, limit: 10)
        XCTAssertEqual(pages.first?.end, 75)
        XCTAssertEqual(pages.last?.end, 200)
        for i in 1..<pages.count {
            XCTAssertEqual(pages[i - 1].end, pages[i].start)
        }
    }

    func testPageLimit() {
        let pages = Pagination.pages(contentHeight: 10000, viewport: 100,
                                     blocks: [], lines: [], limit: 2)
        XCTAssertEqual(pages.count, 2)
        XCTAssertEqual(pages.last?.end, 200)
    }

    func testEmptyDocument() {
        XCTAssertTrue(Pagination.pages(contentHeight: 0, viewport: 100,
                                       blocks: [], lines: [], limit: 2).isEmpty)
    }
}
