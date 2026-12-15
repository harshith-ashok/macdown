import XCTest
@testable import MacDown

/// Key events given to a real document's editor, with Vim mode on.
final class VimControllerTests: XCTestCase {
    private func spin(_ t: TimeInterval = 0.05) { RunLoop.current.run(until: Date().addingTimeInterval(t)) }

    func testKeysEditTheDocument() throws {
        let document = MPDocument()
        document.makeWindowControllers()
        let window = try XCTUnwrap(document.windowControllers.first?.window)
        defer { document.close() }
        spin(0.5)
        let editor = try XCTUnwrap(document.value(forKey: "editor") as? NSTextView)
        // Vim mode may be on in the settings of this Mac.
        (editor.value(forKey: "vim") as? VimController)?.detach()
        let vim = VimController(textView: editor)
        editor.setValue(vim, forKey: "vim")
        defer { editor.setValue(nil, forKey: "vim") }
        let pasteboard = NSPasteboard.general.string(forType: .string)
        defer {
            NSPasteboard.general.clearContents()
            if let text = pasteboard { NSPasteboard.general.setString(text, forType: .string) }
        }

        func press(_ characters: String, code: UInt16 = 0) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
            // The app makes one undo step per event; a test has no events.
            if characters != "u" { editor.undoManager?.beginUndoGrouping() }
            editor.keyDown(with: event)
            if characters != "u" { editor.undoManager?.endUndoGrouping() }
            spin()
        }
        // The bar spans the editor's side and the text ends above it.
        let scroll = try XCTUnwrap(editor.enclosingScrollView)
        let container = try XCTUnwrap(scroll.superview)
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(vim.bar.frame.width, container.bounds.width)
        XCTAssertFalse(vim.bar.frame.intersects(scroll.frame))
        XCTAssertEqual(vim.bar.title, "NORMAL")

        // The block cursor: normal and visual mode cover a character; insert mode has the thin caret.
        func covered() -> [Int] {
            let layout = editor.layoutManager!
            return (0..<(editor.string as NSString).length).filter {
                layout.temporaryAttribute(.backgroundColor, atCharacterIndex: $0, effectiveRange: nil) != nil
            }
        }
        editor.string = "abc\n\nde"
        editor.setSelectedRange(NSRange(location: 1, length: 0))
        NotificationCenter.default.post(name: NSTextView.didChangeSelectionNotification, object: editor)
        XCTAssertEqual(covered(), [1])
        XCTAssertEqual(editor.insertionPointColor.alphaComponent, 0, "the thin caret is hidden")
        editor.setSelectedRange(NSRange(location: 3, length: 0))   // After "c": a click past the end.
        NotificationCenter.default.post(name: NSTextView.didChangeSelectionNotification, object: editor)
        XCTAssertEqual(covered(), [2])
        editor.setSelectedRange(NSRange(location: 7, length: 0))   // End of the text.
        NotificationCenter.default.post(name: NSTextView.didChangeSelectionNotification, object: editor)
        XCTAssertEqual(covered(), [6])
        editor.setSelectedRange(NSRange(location: 4, length: 0))   // Empty line: nothing to cover.
        NotificationCenter.default.post(name: NSTextView.didChangeSelectionNotification, object: editor)
        XCTAssertEqual(covered(), [])
        vim.engine.handle("i")
        NotificationCenter.default.post(name: NSTextView.didChangeSelectionNotification, object: editor)
        XCTAssertEqual(covered(), [])
        XCTAssertEqual(editor.insertionPointColor.alphaComponent, 1, "insert mode has the thin caret")
        vim.engine.handle("<Esc>")
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        vim.engine.handle("v"); vim.engine.handle("l")
        NotificationCenter.default.post(name: NSTextView.didChangeSelectionNotification, object: editor)
        XCTAssertEqual(covered(), [1], "visual mode: the cursor is the moving end")
        vim.engine.handle("<Esc>")

        editor.undoManager?.groupsByEvent = false
        editor.string = "one (two) three"
        editor.setSelectedRange(NSRange(location: 0, length: 0))

        // A bracket typed by a command is not paired by the typing aids.
        try press("r"); try press("(")
        XCTAssertEqual(editor.string, "(ne (two) three")
        try press("w"); try press("d"); try press("w")
        XCTAssertEqual(editor.string, "((two) three")   // "(" is a word of its own.
        try press("u")
        XCTAssertEqual(editor.string, "(ne (two) three")

        try press("A")
        XCTAssertEqual(vim.engine.mode, .insert)
        XCTAssertEqual(vim.bar.title, "INSERT")
        // Typing is left to the text view; a test window gets no text input, so insert directly.
        editor.undoManager?.beginUndoGrouping()
        editor.insertText("!", replacementRange: editor.selectedRange())
        editor.undoManager?.endUndoGrouping()
        try press("\u{1b}", code: 53)
        XCTAssertEqual(editor.string, "(ne (two) three!")
        XCTAssertEqual(vim.engine.mode, .normal)
        try press("d"); try press("d")
        XCTAssertEqual(editor.string, "")
        XCTAssertEqual(vim.bar.position, "Ln 1, Col 1")

        vim.detach()
        container.layoutSubtreeIfNeeded()
        XCTAssertNil(vim.bar.superview)
        XCTAssertEqual(scroll.frame.height, container.bounds.height)
    }
}
