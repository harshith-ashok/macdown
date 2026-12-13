import XCTest
@testable import MacDown

/// The Studio editor styler: what it finds in Markdown source and how it styles it.
final class MarkdownStylerTests: XCTestCase {
    private let font = NSFont.systemFont(ofSize: 16)

    /// A text view with the styler attached; the styler is returned so it stays alive.
    private func styled(_ markdown: String) -> (NSTextView, MarkdownStyler) {
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        view.string = markdown
        let styler = MarkdownStyler(textView: view, font: font, lineSpacing: 6)
        styler.attach()
        return (view, styler)
    }

    private func attribute(_ key: NSAttributedString.Key, at needle: String, in view: NSTextView) -> Any? {
        let location = (view.string as NSString).range(of: needle).location
        return view.textStorage!.attribute(key, at: location, effectiveRange: nil)
    }

    private func size(at needle: String, in view: NSTextView) -> CGFloat {
        (attribute(.font, at: needle, in: view) as? NSFont)?.pointSize ?? 0
    }

    private func isMono(at needle: String, in view: NSTextView) -> Bool {
        (attribute(.font, at: needle, in: view) as? NSFont)?.fontDescriptor.symbolicTraits.contains(.monoSpace) ?? false
    }

    private func color(at needle: String, in view: NSTextView) -> NSColor? {
        attribute(.foregroundColor, at: needle, in: view) as? NSColor
    }

    func testHeadingsAreSizedByLevel() {
        let (view, styler) = styled("# One\n## Two\n### Three\nbody\n")
        withExtendedLifetime(styler) {
            XCTAssertGreaterThan(size(at: "One", in: view), size(at: "Two", in: view))
            XCTAssertGreaterThan(size(at: "Two", in: view), size(at: "Three", in: view))
            XCTAssertGreaterThan(size(at: "Three", in: view), size(at: "body", in: view))
            XCTAssertEqual(size(at: "body", in: view), 16)
        }
    }

    func testMarkersFadeAndTextDoesNot() {
        let (view, styler) = styled("some **bold** and `a*b` here\n")
        withExtendedLifetime(styler) {
            XCTAssertNotEqual(color(at: "**", in: view), color(at: "bold", in: view))
            XCTAssertTrue((attribute(.font, at: "bold", in: view) as! NSFont).fontDescriptor.symbolicTraits.contains(.bold))
            XCTAssertTrue(isMono(at: "a*b", in: view))
            XCTAssertFalse(isMono(at: "here", in: view))
        }
    }

    func testMarkdownInsideFencesIsLiteral() {
        let (view, styler) = styled("```\n# not a heading\n```\n# title\n")
        withExtendedLifetime(styler) {
            XCTAssertTrue(isMono(at: "not a heading", in: view))
            XCTAssertGreaterThan(size(at: "title", in: view), 16)
        }
    }

    func testClosingAFenceRestylesTheLinesAfterIt() {
        let (view, styler) = styled("```\ncode\n\nafter\n")
        withExtendedLifetime(styler) {
            XCTAssertTrue(isMono(at: "after", in: view))
            let location = (view.string as NSString).range(of: "\nafter").location
            view.textStorage!.replaceCharacters(in: NSRange(location: location, length: 0), with: "```\n")
            XCTAssertFalse(isMono(at: "after", in: view))
        }
    }

    func testTypingAHeadingMarkerRestylesOnlyThatParagraph() {
        let (view, styler) = styled("title\nbody\n")
        withExtendedLifetime(styler) {
            view.textStorage!.replaceCharacters(in: NSRange(location: 0, length: 0), with: "# ")
            XCTAssertGreaterThan(size(at: "title", in: view), 16)
            XCTAssertEqual(size(at: "body", in: view), 16)
        }
    }

    func testListItemsHaveAHangingIndent() {
        let (view, styler) = styled("- item\nplain\n")
        withExtendedLifetime(styler) {
            XCTAssertGreaterThan((attribute(.paragraphStyle, at: "item", in: view) as! NSParagraphStyle).headIndent, 0)
            XCTAssertEqual((attribute(.paragraphStyle, at: "plain", in: view) as! NSParagraphStyle).headIndent, 0)
        }
    }

    func testDetachLeavesPlainText() {
        let (view, styler) = styled("`code`\n```\nblock\n```\n")
        styler.detach()
        XCTAssertNil(attribute(.backgroundColor, at: "code", in: view))
        XCTAssertNil(attribute(.backgroundColor, at: "block", in: view))
    }

    /// Typing must stay instant in a long document.
    func testEditingALongDocumentIsFast() {
        let section = "## Heading\n\nSome *text* with `code` and a [link](https://example.com).\n\n- one\n- two\n\n```\nx = 1\n```\n\n"
        let (view, styler) = styled(String(repeating: section, count: 400))   // about 4800 lines
        withExtendedLifetime(styler) {
            let start = Date()
            for _ in 0..<20 {
                view.textStorage!.replaceCharacters(in: NSRange(location: 20, length: 0), with: "a")
            }
            XCTAssertLessThan(Date().timeIntervalSince(start) / 20, 0.05)
        }
    }
}

/// The Studio preview style in a real document window.
final class StudioPreviewTests: XCTestCase {
    private func waitUntil(_ timeout: TimeInterval = 10, _ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
        XCTAssertTrue(condition(), "Timed out", file: file, line: line)
    }

    private func evaluate(_ preview: PreviewController, _ script: String) -> Any? {
        var result: Any?
        var done = false
        preview.webView.evaluateJavaScript(script) { value, _ in result = value; done = true }
        waitUntil { done }
        return result
    }

    func testStudioStyleShowsCodeCardsWithACopyButton() throws {
        let defaults = UserDefaults.standard
        let previous = defaults.string(forKey: "htmlStyleName")
        defaults.set("Studio", forKey: "htmlStyleName")
        defer { defaults.set(previous, forKey: "htmlStyleName") }

        let document = MPDocument()
        document.makeWindowControllers()
        _ = document.windowControllers.first?.window
        defer { document.close() }
        let preview = try XCTUnwrap(document.value(forKey: "previewController") as? PreviewController)
        document.markdown = "# Studio\n\n```swift\nlet x = 1\n```\n"
        (document.value(forKey: "renderer") as? MPRenderer)?.parseAndRenderNow()

        waitUntil { (self.evaluate(preview, "!!document.querySelector('.code-card button')") as? Bool) == true }
        XCTAssertEqual(evaluate(preview, "document.querySelector('.code-card-header span').textContent") as? String, "swift")
        XCTAssertEqual(evaluate(preview, "getComputedStyle(document.body).maxWidth !== 'none'") as? Bool, true)
    }

    func testSwitchingEditorThemesSwapsTheStyler() throws {
        let defaults = UserDefaults.standard
        let previous = defaults.string(forKey: "editorStyleName")
        defaults.set("Studio", forKey: "editorStyleName")
        defer { defaults.set(previous, forKey: "editorStyleName") }

        let document = MPDocument()
        document.makeWindowControllers()
        _ = document.windowControllers.first?.window
        defer { document.close() }
        waitUntil { document.value(forKey: "editorStyler") != nil }
        let editor = try XCTUnwrap(document.value(forKey: "editor") as? NSTextView)
        editor.string = "`code`\n"

        defaults.set("Tomorrow+", forKey: "editorStyleName")
        waitUntil { document.value(forKey: "editorStyler") == nil }
        XCTAssertNil(editor.textStorage?.delegate)

        defaults.set("Studio", forKey: "editorStyleName")
        waitUntil { document.value(forKey: "editorStyler") != nil }
        XCTAssertNotNil(editor.textStorage?.attribute(.backgroundColor, at: 1, effectiveRange: nil))
    }
}

/// The editor, the window and the code colours follow the chosen theme.
final class StudioThemeTests: XCTestCase {
    private func builtIn(_ name: String) throws -> Theme {
        let directory = try XCTUnwrap(Bundle.main.url(forResource: "BuiltinThemes", withExtension: nil))
        return try ThemeManager(builtInDirectory: directory, userDirectory: directory.appendingPathComponent("none")).loadTheme(named: name)
    }

    private func rgb(_ color: NSColor, _ appearance: NSAppearance.Name) -> String {
        var out = ""
        NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
            let c = color.usingColorSpace(.sRGB)!
            out = String(format: "#%02x%02x%02x", Int(c.redComponent * 255 + 0.5), Int(c.greenComponent * 255 + 0.5), Int(c.blueComponent * 255 + 0.5))
        }
        return out
    }

    func testFullBlackIsBlackInBothAppearances() throws {
        let palette = StudioPalette(theme: try builtIn("Full Black"))
        XCTAssertEqual(rgb(palette.paper, .aqua), "#000000")
        XCTAssertEqual(rgb(palette.paper, .darkAqua), "#000000")
        XCTAssertEqual(palette.windowAppearance?.name, .darkAqua)
    }

    func testFullWhiteIsWhiteWithABlueAccentEvenInDarkMode() throws {
        let theme = try builtIn("Full White")
        let palette = StudioPalette(theme: theme)
        XCTAssertEqual(rgb(palette.paper, .darkAqua), "#ffffff")
        XCTAssertEqual(rgb(palette.accent, .darkAqua), "#0a60ff")
        XCTAssertEqual(palette.windowAppearance?.name, .aqua)
        XCTAssertTrue(ThemeCSS.css(for: theme.variant(isDark: true), isDark: true).contains("color-scheme: light"))
    }

    func testWithoutAThemeTheEditorFollowsTheSystem() {
        let palette = StudioPalette(theme: nil)
        XCTAssertNil(palette.windowAppearance)
        XCTAssertNotEqual(rgb(palette.paper, .aqua), rgb(palette.paper, .darkAqua))
    }

    func testNewCodeThemesAreBundled() {
        for name in ["GitHub", "Xcode", "One-Dark", "Dracula"] {
            XCTAssertTrue(MPHighlightingThemeURLForName(name)?.path.contains("CodeThemes") == true, name)
        }
        XCTAssertFalse(MPHighlightingThemeURLForName("twilight")?.path.contains("CodeThemes") == true)
    }
}
