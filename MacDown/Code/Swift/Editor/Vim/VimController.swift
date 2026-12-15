import AppKit

/// Vim mode for one editor: passes its keys to `VimEngine`, shows the block
/// cursor and a small mode label, and runs ":w" and ":q".
@objc(MPVimController)
final class VimController: NSObject, VimBuffer {
    private(set) lazy var engine = VimEngine(buffer: self)
    private unowned let textView: NSTextView
    private let label = NSTextField(labelWithString: "")
    private var block: NSRange?
    /// True while a command changes the text, so typing aids stay out of the way.
    @objc private(set) var isEditing = false

    @objc init(textView: NSTextView) {
        self.textView = textView
        super.init()
        engine.onFileCommand = { [weak self] in self?.run($0) }

        label.font = .monospacedSystemFont(ofSize: 11, weight: .semibold)
        label.drawsBackground = true
        label.backgroundColor = .windowBackgroundColor
        label.textColor = .labelColor
        textView.enclosingScrollView?.addSubview(label)
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                                               name: NSTextView.didChangeSelectionNotification, object: textView)
        refresh()
    }

    @objc func detach() {
        NotificationCenter.default.removeObserver(self)
        removeBlock()
        label.removeFromSuperview()
    }

    // MARK: Keys

    /// False if the text view should handle the key as usual.
    @objc func handle(_ event: NSEvent) -> Bool {
        guard !textView.hasMarkedText(), let key = key(for: event) else { return false }
        let wasInserting = engine.mode == .insert
        guard engine.handle(key) else { return false }
        if wasInserting { textView.breakUndoCoalescing() }
        textView.scrollRangeToVisible(textView.selectedRange())
        refresh()
        return true
    }

    private func key(for event: NSEvent) -> String? {
        let modifiers = event.modifierFlags
        if modifiers.contains(.command) { return nil }
        if event.keyCode == 53 { return "<Esc>" }
        if modifiers.contains(.control) {
            switch event.charactersIgnoringModifiers {
            case "[": return "<Esc>"
            case "r": return "<C-r>"
            case "d": return "<C-d>"
            case "u": return "<C-u>"
            default: return nil
            }
        }
        switch event.keyCode {
        case 36, 76: return "<CR>"
        case 51: return "<BS>"
        default: break
        }
        guard let characters = event.characters else { return nil }
        // Arrows and other function keys move the cursor as usual.
        if let first = characters.unicodeScalars.first, (0xF700...0xF8FF).contains(first.value) { return nil }
        // A dead key has no character yet; it must not start composing outside insert mode.
        return characters.isEmpty && engine.mode == .insert ? nil : characters
    }

    // MARK: Looks

    @objc private func refresh() {
        removeBlock()
        let selection = textView.selectedRange()
        let text = textView.string as NSString
        if engine.mode == .normal, selection.length == 0, selection.location < text.length,
           text.character(at: selection.location) != 10, let layout = textView.layoutManager {
            let range = text.rangeOfComposedCharacterSequence(at: selection.location)
            layout.addTemporaryAttribute(.backgroundColor, value: textView.insertionPointColor.withAlphaComponent(0.4),
                                         forCharacterRange: range)
            block = range
        }

        let name: String
        switch engine.mode {
        case .normal: name = engine.message.isEmpty ? "NORMAL" : engine.message
        case .insert: name = "INSERT"
        case .visual: name = "VISUAL"
        case .visualLine: name = "VISUAL LINE"
        case .commandLine: name = engine.message
        }
        label.stringValue = " \(name) "
        label.sizeToFit()
        if let scroll = label.superview {
            label.setFrameOrigin(NSPoint(x: 6, y: scroll.isFlipped ? scroll.bounds.height - label.frame.height - 6 : 6))
            label.autoresizingMask = scroll.isFlipped ? [.maxXMargin, .minYMargin] : [.maxXMargin, .maxYMargin]
        }
    }

    private func removeBlock() {
        guard let range = block, let layout = textView.layoutManager else { return }
        block = nil
        let valid = NSIntersectionRange(range, NSRange(location: 0, length: (textView.string as NSString).length))
        layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: valid)
    }

    // MARK: Files

    private func run(_ command: VimFileCommand) {
        guard let window = textView.window, let document = window.windowController?.document as? NSDocument else { return }
        switch command {
        case .save: document.save(nil)
        case .close: window.performClose(nil)
        case .saveAndClose:
            document.save(withDelegate: self, didSave: #selector(document(_:didSave:contextInfo:)), contextInfo: nil)
        }
    }

    @objc private func document(_ document: NSDocument, didSave: Bool, contextInfo: UnsafeMutableRawPointer?) {
        if didSave { textView.window?.performClose(nil) }
    }

    // MARK: VimBuffer

    var text: NSString { textView.string as NSString }

    var selection: NSRange {
        get { textView.selectedRange() }
        set { textView.setSelectedRange(newValue) }
    }

    var clipboard: String {
        get { NSPasteboard.general.string(forType: .string) ?? "" }
        set {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(newValue, forType: .string)
        }
    }

    func replace(_ range: NSRange, with string: String) {
        removeBlock()
        isEditing = true
        defer { isEditing = false }
        textView.breakUndoCoalescing()
        guard textView.shouldChangeText(in: range, replacementString: string) else { return }
        textView.textStorage?.replaceCharacters(in: range, with: string)
        textView.didChangeText()
        textView.setSelectedRange(NSRange(location: range.location + (string as NSString).length, length: 0))
    }

    func undo() { textView.undoManager?.undo() }
    func redo() { textView.undoManager?.redo() }
}
