import PDFKit
import XCTest
@testable import MacDown

/// The preview font from `config.yaml`, on screen and on paper.
final class PreviewFontTests: XCTestCase {
    private var directory: URL!
    private var previousService: ThemeService!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        previousService = ThemeService.shared
    }

    override func tearDownWithError() throws {
        ThemeService.shared = previousService
        try? FileManager.default.removeItem(at: directory)
    }

    private func configure(_ yaml: String) throws {
        try yaml.write(to: directory.appendingPathComponent("config.yaml"), atomically: true, encoding: .utf8)
        ThemeService.shared = ThemeService(configDirectory: directory, cacheDirectory: directory.appendingPathComponent("cache"))
    }

    private func css() throws -> String {
        let url = try XCTUnwrap(ThemeService.shared.previewStylesheetURL(isDark: false))
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func waitUntil(_ timeout: TimeInterval = 15, _ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
        XCTAssertTrue(condition(), "Timed out", file: file, line: line)
    }

    func testSizeAndFontBecomeRules() throws {
        try configure("fonts:\n  body: Georgia\n  size: 20\n")
        let css = try css()
        XCTAssertTrue(css.contains("html body { font-family: Georgia, serif; }"))
        XCTAssertTrue(css.contains("html body { font-size: 20px; }"))
    }

    /// Studio is serif, so picking the system font has to change something.
    func testChoosingTheSystemFontWritesARule() throws {
        try configure("fonts:\n  body: System (SF Pro)\n")
        XCTAssertTrue(try css().contains("-apple-system"))
    }

    func testAbsurdSizeIsRejected() {
        XCTAssertThrowsError(try AppConfig.parse("fonts:\n  size: 900\n"))
    }

    func testFontReachesThePreviewAndThePrintedPage() throws {
        try configure("fonts:\n  body: Georgia\n  size: 20\n")
        let document = MPDocument()
        document.makeWindowControllers()
        let window = try XCTUnwrap(document.windowControllers.first?.window)
        window.orderFrontRegardless()
        defer { document.close() }
        let preview = try XCTUnwrap(document.value(forKey: "previewController") as? PreviewController)
        document.markdown = "# Printed heading\n\nA paragraph of body text for the printer.\n"
        (document.value(forKey: "renderer") as? MPRenderer)?.parseAndRenderNow()

        var style = ""
        waitUntil {
            var done = false
            preview.webView.evaluateJavaScript("document.querySelector('p') ? getComputedStyle(document.querySelector('p')).fontFamily + ' ' + getComputedStyle(document.querySelector('p')).fontSize : ''") { value, _ in
                style = value as? String ?? ""; done = true
            }
            while !done { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
            return style.contains("Georgia")
        }
        XCTAssertTrue(style.hasSuffix("20px"), style)

        let pdf = directory.appendingPathComponent("print.pdf")
        let info = NSPrintInfo()
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = pdf
        let operation = preview.printOperation(with: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        waitUntil(30) { PDFDocument(url: pdf)?.page(at: 0)?.string?.contains("paragraph") == true }

        let text = try XCTUnwrap(PDFDocument(url: pdf)?.page(at: 0)?.attributedString)
        var families = Set<String>()
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if let font = value as? NSFont { families.insert(font.fontName) }
        }
        XCTAssertFalse(families.isEmpty)
        XCTAssertTrue(families.allSatisfy { $0.contains("Georgia") }, "Printed with \(families)")
    }

    /// The fonts inside the app have to load, not only be named.
    func testBundledFontLoadsInThePreview() throws {
        try configure("fonts:\n  body: JetBrains Mono Nerd Font\n")
        let document = MPDocument()
        document.makeWindowControllers()
        _ = document.windowControllers.first?.window
        defer { document.close() }
        let preview = try XCTUnwrap(document.value(forKey: "previewController") as? PreviewController)
        document.markdown = "Some text.\n"
        (document.value(forKey: "renderer") as? MPRenderer)?.parseAndRenderNow()

        var status = ""
        waitUntil {
            var done = false
            preview.webView.evaluateJavaScript("Array.from(document.fonts).filter(f => f.family.indexOf('JetBrains') >= 0 && f.status !== 'unloaded').map(f => f.status).join()") { value, _ in
                status = value as? String ?? ""; done = true
            }
            while !done { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
            return status.contains("loaded") || status.contains("error")
        }
        XCTAssertEqual(status, "loaded")
    }
}
