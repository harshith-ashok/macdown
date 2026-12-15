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
        let vim = VimController(textView: editor)
        editor.setValue(vim, forKey: "vim")
        defer { vim.detach(); editor.setValue(nil, forKey: "vim") }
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
        // Typing is left to the text view; a test window gets no text input, so insert directly.
        editor.undoManager?.beginUndoGrouping()
        editor.insertText("!", replacementRange: editor.selectedRange())
        editor.undoManager?.endUndoGrouping()
        try press("\u{1b}", code: 53)
        XCTAssertEqual(editor.string, "(ne (two) three!")
        XCTAssertEqual(vim.engine.mode, .normal)
        try press("d"); try press("d")
        XCTAssertEqual(editor.string, "")
    }
}
