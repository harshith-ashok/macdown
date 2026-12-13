import PDFKit
import XCTest
@testable import MacDown

/// File > Export > PDF: page margins, and readable pages under a dark theme.
final class PrintLayoutTests: XCTestCase {
    private var directory: URL!
    private var previousService: ThemeService!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try "theme: Full Black\n".write(to: directory.appendingPathComponent("config.yaml"), atomically: true, encoding: .utf8)
        previousService = ThemeService.shared
        ThemeService.shared = ThemeService(configDirectory: directory, cacheDirectory: directory.appendingPathComponent("cache"))
    }

    override func tearDownWithError() throws {
        ThemeService.shared = previousService
        try? FileManager.default.removeItem(at: directory)
    }

    private func waitUntil(_ timeout: TimeInterval = 20, _ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
        XCTAssertTrue(condition(), "Timed out", file: file, line: line)
    }

    private func evaluate(_ preview: PreviewController, _ script: String) -> Any? {
        var result: Any?
        var done = false
        preview.webView.evaluateJavaScript(script) { value, _ in result = value; done = true }
        waitUntil { done }
        return result
    }

    func testExportedPagesHaveMarginsAndDarkInkOnWhite() throws {
        let document = MPDocument()
        document.makeWindowControllers()
        let window = try XCTUnwrap(document.windowControllers.first?.window)
        window.orderFrontRegardless()
        defer { document.close() }
        let preview = try XCTUnwrap(document.value(forKey: "previewController") as? PreviewController)
        document.markdown = "# Exported\n\n" + String(repeating: "Body text that fills the line from side to side. ", count: 20)
            + "\n\n```mermaid\ngraph LR; A --> B;\n```\n"
        (document.value(forKey: "renderer") as? MPRenderer)?.parseAndRenderNow()
        waitUntil { (self.evaluate(preview, "!!document.querySelector('.macdown-diagram svg')") as? Bool) == true }

        // A diagram drawn for the dark page gets a light copy for print.
        var prepared = false
        preview.prepareForPrinting { prepared = true }
        waitUntil { prepared }
        XCTAssertEqual(evaluate(preview, "document.querySelectorAll('.macdown-print-only svg').length") as? Int, 1)
        preview.finishPrinting()

        let url = directory.appendingPathComponent("export.pdf")
        document.print(withSettings: [.jobDisposition: NSPrintInfo.JobDisposition.save, .jobSavingURL: url],
                       showPrintPanel: false, delegate: nil, didPrint: nil, contextInfo: nil)
        waitUntil { PDFDocument(url: url)?.page(at: 0)?.string?.contains("Exported") == true }

        // The boxes that hold titles with their content are removed again.
        waitUntil { (self.evaluate(preview, "document.querySelectorAll('.macdown-keep').length") as? Int) == 0 }

        let page = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0))
        let paper = page.bounds(for: .mediaBox)
        let text = try XCTUnwrap(page.selection(for: paper)).bounds(for: page)
        XCTAssertGreaterThan(text.minX, 50, "Left margin")
        XCTAssertLessThan(text.maxX, paper.width - 50, "Right margin")
        XCTAssertLessThan(text.maxY, paper.height - 50, "Top margin")

        // The dark theme stays on screen: the page is white with dark text.
        let image = page.thumbnail(of: paper.size, for: .mediaBox)
        let pixels = try XCTUnwrap(image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) })
        var darkest: CGFloat = 1
        for x in 0..<pixels.pixelsWide {
            for y in 0..<(pixels.pixelsHigh / 4) {
                if let c = pixels.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.9 {
                    darkest = min(darkest, (c.redComponent + c.greenComponent + c.blueComponent) / 3)
                }
            }
        }
        XCTAssertLessThan(darkest, 0.3, "Text must be dark on paper")
    }
}
