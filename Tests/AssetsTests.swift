import XCTest
@testable import rexmd

final class AssetsTests: XCTestCase {
    func testBundledMarkdownParser() {
        let html = Markdown.toHTML("# Hello\n\n**World**\n")
        XCTAssertTrue(html.contains("<h1>Hello</h1>"))
        XCTAssertTrue(html.contains("<strong>World</strong>"))
    }

    func testBundledHighlighter() {
        XCTAssertTrue(Assets.highlightJS.contains("function highlight("))
        XCTAssertTrue(Assets.highlightJS.contains("tok-"))
    }
}
