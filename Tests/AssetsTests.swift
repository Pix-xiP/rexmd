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

    func testBundledThirdPartyLicense() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "marked-LICENSE", withExtension: "md"))
        let license = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(license.contains("Copyright (c) 2018+, MarkedJS"))
        XCTAssertTrue(license.contains("Permission is hereby granted"))
    }
}
