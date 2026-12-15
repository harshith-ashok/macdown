import XCTest
@testable import MacDown

/// Typing swaps the changed blocks in place instead of reloading the preview.
final class PreviewUpdateTests: XCTestCase {
    private var controller: PreviewController!
    private var window: NSWindow!

    override func setUp() {
        let placeholder = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        window = NSWindow(contentRect: placeholder.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView!.addSubview(placeholder)
        controller = PreviewController(replacing: placeholder, delegate: nil)
        window.orderFrontRegardless()
    }

    override func tearDown() {
        controller.tearDown()
        window.close()
    }

    private func wait(_ condition: () -> Bool) {
        let end = Date().addingTimeInterval(10)
        while !condition() && Date() < end { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
        XCTAssertTrue(condition(), "Timed out")
    }

    private func js(_ script: String) -> Any? {
        var result: Any?, done = false
        controller.webView.evaluateJavaScript(script) { value, _ in result = value; done = true }
        wait { done }
        return result
    }

    private func load(_ body: String, head: String = "", title: String = "t") {
        controller.loadHTML("<html><head><title>\(title)</title>\(head)</head><body>\n\(body)\n<!--macdown-scripts-->\n<script>window.scripted = 1</script></body></html>",
                            baseURL: nil)
        wait { !self.controller.isLoading }
    }

    private var bodyText: String { (js("Array.from(document.body.children).filter(function (e) { return e.tagName !== 'SCRIPT' }).map(function (e) { return e.textContent }).join('|')") as? String) ?? "" }

    func testOnlyChangedBlocksAreReplaced() {
        load("<h1>Title</h1>\n<p>one</p>\n<p>three</p>")
        _ = js("window.kept = 1; document.querySelector('h1').kept = 1")
        load("<h1>Title</h1>\n<p>one</p>\n<p>two</p>\n<p>three</p>", title: "new")
        XCTAssertEqual(js("window.kept") as? Int, 1, "The page was reloaded")
        XCTAssertEqual(js("document.querySelector('h1').kept") as? Int, 1, "An unchanged block was replaced")
        XCTAssertEqual(bodyText, "Title|one|two|three")
        XCTAssertEqual(js("document.title") as? String, "new")

        load("<p>one</p>\n<p>one</p>")
        XCTAssertEqual(bodyText, "one|one")
        load("<p>three</p>\n<p>one</p>")
        XCTAssertEqual(bodyText, "three|one")
    }

    func testAWrappedBlockIsKept() {
        load("<pre><code class=\"language-x\">a</code></pre>\n<p>text</p>")
        _ = js("var p = document.querySelector('pre'), d = document.createElement('div'); d.className = 'wrap'; p.parentNode.insertBefore(d, p); d.appendChild(p)")
        load("<pre><code class=\"language-x\">a</code></pre>\n<p>more text</p>")
        XCTAssertEqual(js("document.querySelectorAll('.wrap > pre').length") as? Int, 1)
        XCTAssertEqual(js("document.querySelectorAll('pre').length") as? Int, 1)
    }

    func testChangedStylesReload() {
        load("<p>one</p>")
        _ = js("window.kept = 1")
        load("<p>one</p>", head: "<style>p { color: red }</style>")
        XCTAssertEqual(js("typeof window.kept") as? String, "undefined")
    }
}
