import XCTest
@testable import MacDown

/// Closing of blocks, dashes left as typed and the zoom steps.
final class EditingAidTests: XCTestCase {
    /// `|` marks the cursor.
    private func closed(_ marked: String) -> String? {
        let location = (marked as NSString).range(of: "|").location
        let text = marked.replacingOccurrences(of: "|", with: "")
        guard let closer = BlockCloser.closer(in: text, at: location) else { return nil }
        let result = NSMutableString(string: text)
        result.insert(closer.insertion, at: location)
        result.insert("|", at: location + closer.caretOffset)
        return result as String
    }

    func testClosesBlocks() {
        XCTAssertEqual(closed("```swift|"), "```swift\n|\n```")
        XCTAssertEqual(closed("  ~~~~|"), "  ~~~~\n  |\n  ~~~~")
        XCTAssertEqual(closed("> ```|"), "> ```\n> |\n> ```")
        XCTAssertEqual(closed("$$|"), "$$\n|\n$$")
        XCTAssertEqual(closed("<!--|"), "<!--\n|\n-->")
        XCTAssertEqual(closed("```|\n\n```py\nx\n```\n"), "```\n|\n```\n\n```py\nx\n```\n")
    }

    func testLeavesClosedBlocksAlone() {
        XCTAssertNil(closed("```|\ncode\n```"))
        XCTAssertNil(closed("```\ncode\n```|"))
        XCTAssertNil(closed("$$|\nx\n$$"))
        XCTAssertNil(closed("<!--|\nnote\n-->"))
        XCTAssertNil(closed("```\n$$|\n```"))
        XCTAssertNil(closed("```sw|ift"))
        XCTAssertNil(closed("text|"))
    }

    private func html(_ markdown: String) -> String {
        let options = MPMarkdownRenderOptions()
        options.smartyPants = true
        options.tables = true
        options.autolink = true
        return CMarkEngine().renderMarkdown(markdown, options: options).html
    }

    func testDashesStayAsTyped() {
        let out = html("a -- b --- c \"quoted\" --flag\n")
        XCTAssertTrue(out.contains("a -- b --- c"), out)
        XCTAssertTrue(out.contains("--flag"), out)
        XCTAssertTrue(out.contains("“quoted”"), out)
    }

    func testDashSyntaxStillWorks() {
        XCTAssertTrue(html("Title\n---\n").contains("<h2"))
        XCTAssertTrue(html("a\n\n---\n\nb\n").contains("<hr"))
        XCTAssertTrue(html("| a |\n|---|\n| x -- y |\n").contains("x -- y"))
        XCTAssertTrue(html("see https://example.com/a--b\n").contains("href=\"https://example.com/a--b\""))
    }

    func testZoomSteps() {
        XCTAssertEqual(ViewScale.larger(than: 0), 1.1)
        XCTAssertEqual(ViewScale.smaller(than: 0), 0.9)
        XCTAssertEqual(ViewScale.larger(than: 3), 3)
        XCTAssertEqual(ViewScale.smaller(than: 0.5), 0.5)
    }
}
