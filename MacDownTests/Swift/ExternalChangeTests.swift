import XCTest
@testable import MacDown

final class ExternalChangeTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("ext-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func wait(_ condition: () -> Bool, timeout: TimeInterval = 10) {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
    }

    func testDecision() {
        let data = "new".data(using: .utf8)
        XCTAssertTrue(ExternalChange.shouldReload(diskData: data, editorText: "old", isEdited: false))
        XCTAssertFalse(ExternalChange.shouldReload(diskData: data, editorText: "new", isEdited: false), "own save")
        XCTAssertFalse(ExternalChange.shouldReload(diskData: data, editorText: "old", isEdited: true), "unsaved edits")
        XCTAssertFalse(ExternalChange.shouldReload(diskData: nil, editorText: "old", isEdited: false), "deleted")
        XCTAssertFalse(ExternalChange.shouldReload(diskData: Data([0xFF, 0xFE, 0x00]), editorText: "old", isEdited: false), "not text")
    }

    func testWatcherSeesInPlaceWritesAndReplacements() throws {
        let file = directory.appendingPathComponent("a.md")
        try "one".write(to: file, atomically: false, encoding: .utf8)
        var calls = 0
        let watcher = try XCTUnwrap(ExternalChangeWatcher(fileURL: file) { calls += 1 })
        defer { watcher.stop() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))

        let handle = try FileHandle(forWritingTo: file)
        handle.seekToEndOfFile(); handle.write(Data(" two".utf8)); try handle.close()
        wait { calls >= 1 }
        XCTAssertGreaterThanOrEqual(calls, 1, "in place write")

        let before = calls
        try "three".write(to: file, atomically: true, encoding: .utf8)   // Replaces the file.
        wait { calls > before }
        XCTAssertGreaterThan(calls, before, "replacement")

        let other = calls
        try "x".write(to: directory.appendingPathComponent("b.md"), atomically: true, encoding: .utf8)
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        XCTAssertEqual(calls, other, "another file")
    }

    func testOpenDocumentFollowsTheFile() throws {
        let file = directory.appendingPathComponent("doc.md")
        try "# one\n\nline two\n".write(to: file, atomically: true, encoding: .utf8)
        let document = try MPDocument(contentsOf: file, ofType: "net.daringfireball.markdown")
        document.makeWindowControllers()
        _ = try XCTUnwrap(document.windowControllers.first?.window)
        defer { document.close() }
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let editor = try XCTUnwrap(document.value(forKey: "editor") as? NSTextView)
        XCTAssertEqual(editor.string, "# one\n\nline two\n")
        editor.setSelectedRange(NSRange(location: 8, length: 0))

        try "# one\n\nline two\nadded elsewhere\n".write(to: file, atomically: true, encoding: .utf8)
        wait { editor.string.contains("added elsewhere") }
        XCTAssertEqual(editor.string, "# one\n\nline two\nadded elsewhere\n")
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 8, length: 0))
        XCTAssertFalse(document.isDocumentEdited)

        // With unsaved edits here, the file does not overwrite them.
        editor.undoManager?.groupsByEvent = false
        editor.undoManager?.beginUndoGrouping()
        editor.insertText("mine ", replacementRange: NSRange(location: 0, length: 0))
        editor.undoManager?.endUndoGrouping()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        XCTAssertTrue(editor.undoManager === document.undoManager, "the text view undoes through the document")
        XCTAssertTrue(document.isDocumentEdited)
        try "# other\n".write(to: file, atomically: true, encoding: .utf8)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertTrue(editor.string.hasPrefix("mine "))
    }
}
