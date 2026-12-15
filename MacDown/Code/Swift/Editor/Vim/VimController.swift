import AppKit

/// Vim mode for one editor: passes its keys to `VimEngine`, shows the block
/// cursor and a status bar coloured by mode, and runs ":w" and ":q".
@objc(MPVimController)
final class VimController: NSObject, VimBuffer {
    private(set) lazy var engine = VimEngine(buffer: self)
    private unowned let textView: NSTextView
    let bar = VimStatusBar()
    private var block: NSRange?
    /// The caret colour while the thin caret is hidden (normal and visual mode).
    private var shownCaretColor: NSColor?
    /// True while a command changes the text, so typing aids stay out of the way.
    @objc private(set) var isEditing = false

    @objc init(textView: NSTextView) {
        self.textView = textView
        super.init()
        engine.onFileCommand = { [weak self] in self?.run($0) }

        installBar()
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                                               name: NSTextView.didChangeSelectionNotification, object: textView)
        refresh()
    }

    @objc func detach() {
        NotificationCenter.default.removeObserver(self)
        removeBlock()
        showCaret()
        makeRoom(-VimStatusBar.height)
        bar.removeFromSuperview()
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

    /// The bar takes the bottom of the editor's side of the window; the text ends above it.
    private func installBar() {
        guard let scroll = textView.enclosingScrollView, let container = scroll.superview else { return }
        let height = VimStatusBar.height
        bar.frame = NSRect(x: 0, y: container.isFlipped ? container.bounds.height - height : 0,
                           width: container.bounds.width, height: height)
        bar.autoresizingMask = container.isFlipped ? [.width, .minYMargin] : [.width, .maxYMargin]
        makeRoom(height)
        container.addSubview(bar)
    }

    /// Moves what is pinned to the bottom (the text, the word count) up or back down.
    private func makeRoom(_ height: CGFloat) {
        guard bar.superview != nil || height > 0,
              let container = textView.enclosingScrollView?.superview else { return }
        for constraint in container.constraints where constraint.firstItem === container
            && constraint.firstAttribute == .bottom && constraint.secondAttribute == .bottom {
            constraint.constant += height
        }
    }

    @objc private func refresh() {
        removeBlock()
        let selection = textView.selectedRange()
        let text = textView.string as NSString
        // Block cursor in normal and visual mode, the thin caret in insert mode.
        let blockMode = engine.mode != .insert && engine.mode != .commandLine
        if blockMode, let layout = textView.layoutManager, let at = blockLocation(selection, text) {
            let range = text.rangeOfComposedCharacterSequence(at: at)
            layout.addTemporaryAttribute(.backgroundColor,
                                         value: VimStatusBar.color(for: engine.mode).withAlphaComponent(engine.mode == .normal ? 0.4 : 0.6),
                                         forCharacterRange: range)
            block = range
            hideCaret()
        } else if engine.mode == .normal {
            hideCaret()   // On an empty line there is no character to cover.
        } else {
            showCaret()
        }

        let before = text.substring(to: min(selection.location, text.length)).components(separatedBy: "\n")
        bar.show(engine.mode, message: engine.message,
                 position: "Ln \(before.count), Col \((before.last ?? "").count + 1)")
    }

    /// The character the cursor is on: the selection's end in visual mode.
    private func blockLocation(_ selection: NSRange, _ text: NSString) -> Int? {
        let at: Int
        switch engine.mode {
        case .normal:
            guard selection.length == 0 else { return nil }
            // After the last character of a line (a click past its end): the cursor sits on that character.
            var location = selection.location
            if location > 0, location >= text.length || text.character(at: location) == 10,
               text.character(at: location - 1) != 10 {
                location = text.rangeOfComposedCharacterSequence(at: location - 1).location
            }
            at = location
        case .visual, .visualLine: at = engine.cursorLocation
        default: return nil
        }
        return at < text.length && text.character(at: at) != 10 ? at : nil
    }

    private func hideCaret() {
        if shownCaretColor == nil { shownCaretColor = textView.insertionPointColor }
        textView.insertionPointColor = .clear
        setIndicators(hidden: true)
    }

    /// Newer systems draw the caret with its own view, which may ignore the colour.
    private func setIndicators(hidden: Bool) {
        guard #available(macOS 14, *) else { return }
        for case let indicator as NSTextInsertionIndicator in textView.subviews {
            indicator.displayMode = hidden ? .hidden : .automatic
        }
    }

    private func showCaret() {
        guard let color = shownCaretColor else { return }
        textView.insertionPointColor = color
        shownCaretColor = nil
        setIndicators(hidden: false)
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

/// The strip under the editor: the mode on its own colour, what is being typed
/// after ":" or "/", and where the cursor is.
final class VimStatusBar: NSView {
    static let height: CGFloat = 24

    private(set) var title = ""
    private(set) var message = ""
    private(set) var position = ""
    private var mode = VimEngine.Mode.normal

    static func color(for mode: VimEngine.Mode) -> NSColor {
        switch mode {
        case .normal: return NSColor(srgbRed: 0.13, green: 0.36, blue: 0.72, alpha: 1)
        case .insert: return NSColor(srgbRed: 0.11, green: 0.48, blue: 0.23, alpha: 1)
        case .visual, .visualLine: return NSColor(srgbRed: 0.47, green: 0.25, blue: 0.66, alpha: 1)
        case .commandLine: return NSColor(srgbRed: 0.66, green: 0.35, blue: 0.02, alpha: 1)
        }
    }

    func show(_ mode: VimEngine.Mode, message: String, position: String) {
        switch mode {
        case .normal: title = "NORMAL"
        case .insert: title = "INSERT"
        case .visual: title = "VISUAL"
        case .visualLine: title = "VISUAL LINE"
        case .commandLine: title = "COMMAND"
        }
        (self.mode, self.message, self.position) = (mode, message, position)
        setAccessibilityLabel("\(title) \(message)")
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        Self.color(for: mode).setFill()
        bounds.fill()

        func text(_ string: String, _ font: NSFont) -> NSAttributedString {
            NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: NSColor.white])
        }
        let left = text(title, .systemFont(ofSize: 11, weight: .bold))
        let middle = text(message, .monospacedSystemFont(ofSize: 12, weight: .regular))
        let right = text(position, .monospacedDigitSystemFont(ofSize: 11, weight: .medium))
        func y(_ s: NSAttributedString) -> CGFloat { (bounds.height - s.size().height) / 2 }

        left.draw(at: NSPoint(x: 10, y: y(left)))
        let end = bounds.width - right.size().width - 10
        right.draw(at: NSPoint(x: end, y: y(right)))
        let start = 10 + left.size().width + 14
        middle.draw(with: NSRect(x: start, y: y(middle), width: max(0, end - start - 10), height: middle.size().height),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
