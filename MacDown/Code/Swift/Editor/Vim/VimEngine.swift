import Foundation

/// What the Vim engine needs from an editor.
protocol VimBuffer: AnyObject {
    var text: NSString { get }
    var selection: NSRange { get set }
    var clipboard: String { get set }
    func replace(_ range: NSRange, with string: String)
    func undo()
    func redo()
}

/// The ":" commands that act on the document.
enum VimFileCommand: Equatable {
    case save, close, saveAndClose
}

/// Vim's modes and commands. Keys are single characters, or "<Esc>", "<CR>",
/// "<BS>", "<C-r>", "<C-d>" and "<C-u>".
///
/// In insert mode only Escape is taken; everything else types as usual.
final class VimEngine {
    enum Mode: Equatable { case normal, insert, visual, visualLine, commandLine }

    private(set) var mode = Mode.normal
    /// ":" or "/" plus what was typed, or a message about the last command.
    private(set) var message = ""
    var onFileCommand: ((VimFileCommand) -> Void)?

    private unowned let buffer: VimBuffer

    // The command being typed.
    private var count = 0
    private var operatorKey: Character?
    private var operatorCount = 0
    private var prefix: Character?      // g, f, F, t, T, r, i or a

    private var cursor = 0
    /// The character the cursor is on (the moving end of a visual selection).
    var cursorLocation: Int { cursor }
    private var anchor = 0              // Visual mode.
    private var expected = NSRange(location: NSNotFound, length: 0)
    private var column: Int?            // Kept by j and k.
    private var lastFind: (kind: Character, target: unichar)?
    private var lastSearch = ""

    // For ".".
    private var keys: [String] = []
    private var lastChange: (keys: [String], inserted: String)?
    private var insertStart = 0
    private var replaying = false

    init(buffer: VimBuffer) {
        self.buffer = buffer
    }

    // MARK: Keys

    /// True if the key was used and must not reach the text view.
    @discardableResult
    func handle(_ key: String) -> Bool {
        adoptSelection()
        switch mode {
        case .insert:
            guard key == "<Esc>" else { return false }
            leaveInsert()
        case .commandLine:
            commandLine(key)
        case .normal, .visual, .visualLine:
            message = ""
            keys.append(key)
            command(key)
        }
        return true
    }

    /// The mouse or a menu may have moved the selection since the last key.
    private func adoptSelection() {
        let selection = buffer.selection
        guard selection != expected, mode != .insert else { return }
        cursor = selection.location
        if selection.length > 0 {
            anchor = selection.location
            cursor = previous(NSMaxRange(selection))
            mode = .visual
        } else if mode != .commandLine {
            mode = .normal
            cursor = clamped(cursor)
        }
        column = nil
        expected = selection
    }

    private func select(_ range: NSRange) {
        expected = range
        buffer.selection = range
    }

    /// Shows the cursor (or the visual selection) for the current state.
    private func show() {
        switch mode {
        case .visual:
            let low = min(anchor, cursor), high = max(anchor, cursor)
            select(NSRange(location: low, length: next(high) - low))
        case .visualLine:
            select(lines(from: min(anchor, cursor), to: max(anchor, cursor)))
        default:
            select(NSRange(location: cursor, length: 0))
        }
    }

    private func reset() {
        count = 0; operatorCount = 0; operatorKey = nil; prefix = nil
    }

    /// The command did not change text, so "." does not repeat it.
    private func done() {
        reset()
        keys = []
        if mode == .normal { cursor = clamped(cursor) }
        show()
    }

    /// The command changed text.
    private func changed() {
        if !replaying { lastChange = (keys, "") }
        reset()
        keys = []
        if mode == .normal { cursor = clamped(cursor) }
        show()
    }

    private func command(_ key: String) {
        if key == "<Esc>" {
            mode = .normal
            return done()
        }
        let named: [String: Character] = ["<CR>": "\n", "<BS>": "\u{8}", "<C-r>": "\u{12}", "<C-d>": "\u{4}", "<C-u>": "\u{15}"]
        guard let c = named[key] ?? (key.count == 1 ? key.first : nil) else { return done() }

        if let pending = prefix {
            prefix = nil
            return finish(pending, c)
        }
        if let digit = c.wholeNumberValue, c.isASCII, digit > 0 || count > 0 {
            count = min(count * 10 + digit, 100_000)
            return
        }
        if "gfFtTr".contains(c) {
            prefix = c
            return
        }
        if (operatorKey != nil || mode != .normal), c == "i" || c == "a" {
            prefix = c
            return
        }
        if let op = operatorKey {
            if c == op { return operateOnLines(op) }
            return motion(c)
        }
        if mode != .normal, visualCommand(c) { return }
        if "dcy<>".contains(c), mode == .normal {
            operatorKey = c
            operatorCount = count
            count = 0
            return
        }
        normalCommand(c)
    }

    /// The second key of a two key command.
    private func finish(_ first: Character, _ c: Character) {
        switch first {
        case "g":
            if c == "g" { return motion("\u{1}") }
            done()
        case "f", "F", "t", "T":
            guard let target = String(c).utf16.first else { return done() }
            lastFind = (first, target)
            motion(";", as: first)
        case "r":
            replaceCharacter(with: c)
        default:
            textObject(around: first == "a", c)
        }
    }

    // MARK: Motions

    private struct Motion {
        var target: Int
        var inclusive = false
        var linewise = false
        var keepColumn = false
    }

    private var repeatCount: Int? {
        if count == 0 && operatorCount == 0 { return nil }
        return max(count, 1) * max(operatorCount, 1)
    }

    private func target(of c: Character, find: Character?) -> Motion? {
        let text = buffer.text, length = text.length
        let given = repeatCount, n = given ?? 1
        var i = cursor
        switch c {
        case "h", "\u{8}":
            for _ in 0..<n where i > lineStart(i) { i = previous(i) }
            return Motion(target: i)
        case "l", " ":
            for _ in 0..<n where i < lineEnd(i) { i = next(i) }
            return Motion(target: i)
        case "j", "k", "+", "-", "\n", "\u{4}", "\u{15}":
            let down = "j+\n\u{4}".contains(c)
            let steps = c == "\u{4}" || c == "\u{15}" ? 15 * n : n
            let wanted = column ?? cursor - lineStart(cursor)
            var line = lineStart(cursor), moved = false
            for _ in 0..<steps {
                if down {
                    let end = lineEnd(line)
                    if end >= length { break }
                    line = end + 1
                } else {
                    if line == 0 { break }
                    line = lineStart(line - 1)
                }
                moved = true
            }
            if !moved { return nil }
            if "+-\n".contains(c) { return Motion(target: firstNonBlank(line), linewise: true) }
            column = wanted
            var at = line
            while at < lineEnd(line), next(at) - line <= wanted { at = next(at) }
            return Motion(target: at, linewise: true, keepColumn: true)
        case "0": return Motion(target: lineStart(i))
        case "^", "_": return Motion(target: firstNonBlank(lineStart(i)))
        case "$":
            for _ in 1..<max(n, 1) where lineEnd(i) < length { i = lineEnd(i) + 1 }
            column = Int.max / 2
            return Motion(target: max(lineStart(i), previous(lineEnd(i))), inclusive: true, keepColumn: true)
        case "w", "W":
            for _ in 0..<n { i = nextWord(i, big: c == "W") }
            return Motion(target: i)
        case "b", "B":
            for _ in 0..<n { i = previousWord(i, big: c == "B") }
            return Motion(target: i)
        case "e", "E":
            for _ in 0..<n { i = wordEnd(i, big: c == "E") }
            return Motion(target: i, inclusive: true)
        case "G", "\u{1}":
            var line = c == "G" && given == nil ? lineStart(length) : 0
            if let number = given {
                for _ in 1..<max(number, 1) where lineEnd(line) < length { line = lineEnd(line) + 1 }
            }
            return Motion(target: firstNonBlank(line), linewise: true)
        case "{", "}":
            for _ in 0..<n { i = paragraph(from: i, forward: c == "}") }
            return Motion(target: i)
        case "%":
            return matchingBracket(from: i).map { Motion(target: $0, inclusive: true) }
        case ";", ",":
            guard let last = lastFind else { return nil }
            var kind = find ?? last.kind
            if c == "," { kind = Character(kind.isUppercase ? kind.lowercased() : kind.uppercased()) }
            return findCharacter(kind, last.target, count: n)
        case "n", "N":
            var at: Int? = i
            for _ in 0..<n { at = at.flatMap { search(lastSearch, from: $0, forward: c == "n") } }
            return at.map { Motion(target: $0) }
        default:
            return nil
        }
    }

    private func motion(_ c: Character, as find: Character? = nil) {
        // "cw" changes to the end of the word, not up to the next one.
        var c = c
        if operatorKey == "c", c == "w" || c == "W", cursor < buffer.text.length, !isBlank(buffer.text.character(at: cursor)) {
            let big = c == "W"
            let atEnd = cursor + 1 >= buffer.text.length || kind(buffer.text.character(at: cursor + 1), big) != kind(buffer.text.character(at: cursor), big)
            if atEnd && max(count, 1) * max(operatorCount, 1) == 1 { c = "l" } else { c = big ? "E" : "e" }
        }
        guard let motion = target(of: c, find: find) else { return done() }
        if !motion.keepColumn { column = nil }

        guard let op = operatorKey else {
            cursor = min(motion.target, buffer.text.length)
            return done()
        }
        if motion.linewise {
            return operate(op, lines(from: min(cursor, motion.target), to: max(cursor, motion.target)), linewise: true)
        }
        var low = min(cursor, motion.target), high = max(cursor, motion.target)
        if motion.inclusive { high = next(high) }
        // "dw" on the last word of a line leaves the line break.
        if (c == "w" || c == "W"), high > lineEnd(low), lineEnd(low) > low { high = lineEnd(low) }
        operate(op, NSRange(location: low, length: max(0, high - low)), linewise: false)
    }

    // MARK: Operators

    private func operateOnLines(_ op: Character) {
        var last = lineStart(cursor)
        for _ in 1..<(repeatCount ?? 1) where lineEnd(last) < buffer.text.length { last = lineEnd(last) + 1 }
        operate(op, lines(from: cursor, to: last), linewise: true)
    }

    private func operate(_ op: Character, _ range: NSRange, linewise: Bool) {
        let text = buffer.text
        var copied = text.substring(with: range)
        if linewise && !copied.hasSuffix("\n") { copied += "\n" }
        switch op {
        case "y":
            buffer.clipboard = copied
            if !linewise { cursor = range.location } else if range.location < lineStart(cursor) { cursor = range.location }
            mode = .normal
            done()
        case "d":
            buffer.clipboard = copied
            var cut = range
            // Deleting the last line takes the line break before it.
            if linewise, cut.location > 0, NSMaxRange(cut) == text.length, !text.substring(with: cut).hasSuffix("\n") {
                cut = NSRange(location: cut.location - 1, length: cut.length + 1)
            }
            buffer.replace(cut, with: "")
            cursor = linewise ? firstNonBlank(lineStart(min(cut.location, buffer.text.length))) : cut.location
            mode = .normal
            changed()
        case "c":
            buffer.clipboard = copied
            var cut = range
            if linewise {
                if cut.length > 0, text.character(at: NSMaxRange(cut) - 1) == 10 { cut.length -= 1 }
                let indent = firstNonBlank(cut.location)
                cut = NSRange(location: indent, length: max(0, NSMaxRange(cut) - indent))
            }
            buffer.replace(cut, with: "")
            cursor = cut.location
            enterInsert()
        case ">", "<":
            var changedLines = text.substring(with: range).components(separatedBy: "\n")
            let trailing = changedLines.last == ""
            if trailing { changedLines.removeLast() }
            changedLines = changedLines.map { line in
                if op == ">" { return line.isEmpty ? line : "    " + line }
                if line.hasPrefix("\t") { return String(line.dropFirst()) }
                return String(line.dropFirst(min(4, line.prefix(while: { $0 == " " }).count)))
            }
            buffer.replace(range, with: changedLines.joined(separator: "\n") + (trailing ? "\n" : ""))
            cursor = firstNonBlank(range.location)
            mode = .normal
            changed()
        default:
            done()
        }
    }

    // MARK: Normal and visual commands

    private func normalCommand(_ c: Character) {
        let text = buffer.text, n = max(count, 1)
        switch c {
        case "i": enterInsert()
        case "a":
            if cursor < lineEnd(cursor) { cursor = next(cursor) }
            enterInsert()
        case "I": cursor = firstNonBlank(lineStart(cursor)); enterInsert()
        case "A": cursor = lineEnd(cursor); enterInsert()
        case "o", "O":
            let start = lineStart(cursor)
            let indent = text.substring(with: NSRange(location: start, length: firstNonBlank(start) - start))
            if c == "o" {
                let end = lineEnd(cursor)
                buffer.replace(NSRange(location: end, length: 0), with: "\n" + indent)
                cursor = end + 1 + (indent as NSString).length
            } else {
                buffer.replace(NSRange(location: start, length: 0), with: indent + "\n")
                cursor = start + (indent as NSString).length
            }
            enterInsert()
        case "v", "V":
            anchor = cursor
            mode = c == "v" ? .visual : .visualLine
            done()
        case "x", "X", "s":
            var end = cursor, start = cursor
            if c == "X" { for _ in 0..<n where start > lineStart(cursor) { start = previous(start) } }
            else { for _ in 0..<n where end < lineEnd(cursor) { end = next(end) } }
            if end > start {
                operate(c == "s" ? "c" : "d", NSRange(location: start, length: end - start), linewise: false)
            } else if c == "s" { enterInsert() } else { done() }
        case "S": operatorKey = "c"; operateOnLines("c")
        case "Y": operatorKey = "y"; operateOnLines("y")
        case "D", "C":
            let end = lineEnd(cursor)
            operate(c == "D" ? "d" : "c", NSRange(location: cursor, length: end - cursor), linewise: false)
        case "J":
            for _ in 0..<max(n - 1, 1) { joinLine() }
            changed()
        case "~":
            var end = cursor
            for _ in 0..<n where end < lineEnd(cursor) { end = next(end) }
            swapCase(NSRange(location: cursor, length: end - cursor))
            cursor = end
            changed()
        case "p", "P": paste(before: c == "P", count: n)
        case "u":
            for _ in 0..<n { buffer.undo() }
            cursor = buffer.selection.location
            expected = buffer.selection
            done()
        case "\u{12}":
            for _ in 0..<n { buffer.redo() }
            cursor = buffer.selection.location
            expected = buffer.selection
            done()
        case ".": repeatLastChange()
        case ":", "/":
            mode = .commandLine
            message = String(c)
            reset()
            keys = []
        case "*":
            let word = wordRange(at: cursor, big: false, around: false)
            if word.length > 0 {
                lastSearch = text.substring(with: word)
                if let found = search(lastSearch, from: cursor, forward: true) { cursor = found }
            }
            done()
        default:
            motion(c)
        }
    }

    /// Commands that act on the visual selection. False for motions.
    private func visualCommand(_ c: Character) -> Bool {
        let linewise = mode == .visualLine
        let range = linewise ? lines(from: min(anchor, cursor), to: max(anchor, cursor))
            : NSRange(location: min(anchor, cursor), length: next(max(anchor, cursor)) - min(anchor, cursor))
        switch c {
        case "d", "x", "y", "c", "s", ">", "<":
            let op: Character = c == "x" ? "d" : c == "s" ? "c" : c
            cursor = range.location
            mode = .normal
            operate(op, range, linewise: linewise || op == ">" || op == "<")
        case "~":
            swapCase(range)
            cursor = range.location
            mode = .normal
            changed()
        case "p", "P":
            var pasted = buffer.clipboard
            if linewise && !pasted.hasSuffix("\n") { pasted += "\n" }
            buffer.clipboard = buffer.text.substring(with: range)
            buffer.replace(range, with: pasted)
            cursor = range.location
            mode = .normal
            changed()
        case "J":
            cursor = range.location
            let joins = max(1, buffer.text.substring(with: range).components(separatedBy: "\n").count - (linewise ? 2 : 1))
            mode = .normal
            for _ in 0..<joins { joinLine() }
            changed()
        case "o":
            swap(&anchor, &cursor)
            done()
        case "v", "V":
            let wanted: Mode = c == "v" ? .visual : .visualLine
            mode = mode == wanted ? .normal : wanted
            done()
        default:
            return false
        }
        return true
    }

    private func replaceCharacter(with c: Character) {
        var end = cursor
        let n = max(count, 1)
        var replaced = 0
        while replaced < n, end < lineEnd(cursor) { end = next(end); replaced += 1 }
        guard replaced == n, c != "\u{8}" else { return done() }
        buffer.replace(NSRange(location: cursor, length: end - cursor), with: String(repeating: c, count: n))
        cursor += String(repeating: c, count: n - 1).utf16.count
        changed()
    }

    private func joinLine() {
        let end = lineEnd(cursor)
        guard end < buffer.text.length else { return }
        var after = end + 1
        while after < buffer.text.length, buffer.text.character(at: after) == 32 || buffer.text.character(at: after) == 9 { after += 1 }
        buffer.replace(NSRange(location: end, length: after - end), with: " ")
        cursor = end
    }

    private func swapCase(_ range: NSRange) {
        let swapped = String(buffer.text.substring(with: range).map {
            $0.isUppercase ? Character($0.lowercased()) : Character(String($0).uppercased().first.map(String.init) ?? String($0))
        })
        buffer.replace(range, with: swapped)
    }

    private func paste(before: Bool, count n: Int) {
        let clip = buffer.clipboard
        guard !clip.isEmpty else { return done() }
        var pasted = String(repeating: clip, count: n)
        if clip.hasSuffix("\n") {
            var at = before ? lineStart(cursor) : lineEnd(cursor) + 1
            if at > buffer.text.length {   // After a last line without a line break.
                at = buffer.text.length
                pasted = "\n" + pasted.dropLast()
                buffer.replace(NSRange(location: at, length: 0), with: pasted)
                cursor = at + 1
            } else {
                buffer.replace(NSRange(location: at, length: 0), with: pasted)
                cursor = firstNonBlank(at)
            }
        } else {
            let at = before || cursor >= lineEnd(cursor) ? cursor : next(cursor)
            buffer.replace(NSRange(location: at, length: 0), with: pasted)
            cursor = previous(at + (pasted as NSString).length)
        }
        changed()
    }

    private func textObject(around: Bool, _ c: Character) {
        var range: NSRange?
        var linewise = false
        switch c {
        case "w", "W": range = wordRange(at: cursor, big: c == "W", around: around)
        case "p":
            range = paragraphRange(at: cursor, around: around)
            linewise = true
        case "\"", "'", "`": range = quoteRange(at: cursor, quote: String(c).utf16.first!, around: around)
        case "(", ")", "b": range = blockRange(at: cursor, open: "(", close: ")", around: around)
        case "[", "]": range = blockRange(at: cursor, open: "[", close: "]", around: around)
        case "{", "}", "B": range = blockRange(at: cursor, open: "{", close: "}", around: around)
        case "<", ">": range = blockRange(at: cursor, open: "<", close: ">", around: around)
        default: break
        }
        guard let found = range else { return done() }
        if let op = operatorKey {
            guard found.length > 0 || op == "c" else { return done() }
            cursor = found.location
            operate(op, found, linewise: linewise)
        } else if found.length > 0 {
            anchor = found.location
            cursor = previous(NSMaxRange(found))
            if linewise { mode = .visualLine }
            done()
        } else {
            done()
        }
    }

    // MARK: Insert mode and "."

    private func enterInsert() {
        mode = .insert
        insertStart = cursor
        if !replaying { lastChange = (keys, "") }
        reset()
        keys = []
        show()
    }

    private func leaveInsert() {
        cursor = buffer.selection.location
        if !replaying, cursor >= insertStart, cursor <= buffer.text.length {
            lastChange?.inserted = buffer.text.substring(with: NSRange(location: insertStart, length: cursor - insertStart))
        }
        mode = .normal
        if cursor > lineStart(cursor) { cursor = previous(cursor) }
        column = nil
        done()
    }

    private func repeatLastChange() {
        reset()
        keys = []
        guard let change = lastChange, !replaying else { return done() }
        replaying = true
        defer { replaying = false }
        for key in change.keys { handle(key) }
        if mode == .insert {
            buffer.replace(buffer.selection, with: change.inserted)
            select(NSRange(location: buffer.selection.location, length: 0))
            expected = buffer.selection
            handle("<Esc>")
        }
        keys = []
    }

    // MARK: Command line

    private func commandLine(_ key: String) {
        switch key {
        case "<Esc>":
            message = ""
            mode = .normal
        case "<BS>":
            message.removeLast()
            if message.isEmpty { mode = .normal }
        case "<CR>":
            let line = message
            message = ""
            mode = .normal
            if line.hasPrefix("/") { runSearch(String(line.dropFirst())) } else { runCommand(String(line.dropFirst())) }
        default:
            if key.count == 1 { message += key }
        }
        show()
    }

    private func runSearch(_ term: String) {
        if !term.isEmpty { lastSearch = term }
        if let found = search(lastSearch, from: cursor, forward: true) {
            cursor = found
        } else {
            message = "Pattern not found: \(lastSearch)"
        }
    }

    private func runCommand(_ command: String) {
        switch command.trimmingCharacters(in: .whitespaces) {
        case "w": onFileCommand?(.save)
        case "q", "q!": onFileCommand?(.close)
        case "wq", "x": onFileCommand?(.saveAndClose)
        case "$": cursor = firstNonBlank(lineStart(buffer.text.length))
        case "": break
        case let other:
            guard let number = Int(other), number > 0 else { message = "Not a command: \(other)"; return }
            var line = 0
            for _ in 1..<number where lineEnd(line) < buffer.text.length { line = lineEnd(line) + 1 }
            cursor = firstNonBlank(line)
        }
    }

    /// Ignores case unless the term has a capital. Wraps around.
    private func search(_ term: String, from: Int, forward: Bool) -> Int? {
        guard !term.isEmpty else { return nil }
        let text = buffer.text
        var options: NSString.CompareOptions = term == term.lowercased() ? [.caseInsensitive] : []
        if !forward { options.insert(.backwards) }
        let start = forward ? min(next(from), text.length) : from
        let first = forward ? NSRange(location: start, length: text.length - start) : NSRange(location: 0, length: start)
        var found = text.range(of: term, options: options, range: first)
        if found.location == NSNotFound { found = text.range(of: term, options: options) }
        return found.location == NSNotFound ? nil : found.location
    }

    // MARK: Text

    private func next(_ i: Int) -> Int {
        let text = buffer.text
        return i < text.length ? NSMaxRange(text.rangeOfComposedCharacterSequence(at: i)) : text.length
    }

    private func previous(_ i: Int) -> Int {
        i > 0 ? buffer.text.rangeOfComposedCharacterSequence(at: min(i, buffer.text.length) - 1).location : 0
    }

    private func lineStart(_ i: Int) -> Int {
        let text = buffer.text
        var at = min(i, text.length)
        while at > 0, text.character(at: at - 1) != 10 { at -= 1 }
        return at
    }

    /// The position of the line break, or the end of the text.
    private func lineEnd(_ i: Int) -> Int {
        let text = buffer.text
        var at = min(i, text.length)
        while at < text.length, text.character(at: at) != 10 { at += 1 }
        return at
    }

    /// Whole lines, with their line breaks.
    private func lines(from: Int, to: Int) -> NSRange {
        let start = lineStart(from), end = min(lineEnd(to) + 1, buffer.text.length)
        return NSRange(location: start, length: end - start)
    }

    /// In normal mode the cursor sits on a character, not after the line.
    private func clamped(_ i: Int) -> Int {
        let at = min(max(i, 0), buffer.text.length)
        let start = lineStart(at), end = lineEnd(at)
        return at >= end && end > start ? previous(end) : at
    }

    private func firstNonBlank(_ lineStart: Int) -> Int {
        let text = buffer.text
        var i = lineStart
        while i < text.length, text.character(at: i) == 32 || text.character(at: i) == 9 { i += 1 }
        return i
    }

    private func isBlank(_ c: unichar) -> Bool { c == 32 || c == 9 || c == 10 || c == 13 }

    /// 0 blank, 1 word, 2 punctuation. "W" motions see no difference between the last two.
    private func kind(_ c: unichar, _ big: Bool) -> Int {
        if isBlank(c) { return 0 }
        if big { return 1 }
        if c == 95 || (0xD800...0xDFFF).contains(c) { return 1 }
        return UnicodeScalar(c).map { CharacterSet.alphanumerics.contains($0) } == true ? 1 : 2
    }

    private func nextWord(_ from: Int, big: Bool) -> Int {
        let text = buffer.text
        var i = from
        guard i < text.length else { return i }
        let start = kind(text.character(at: i), big)
        if start != 0 { while i < text.length, kind(text.character(at: i), big) == start { i += 1 } }
        while i < text.length, kind(text.character(at: i), big) == 0 {
            // An empty line counts as a word.
            if text.character(at: i) == 10, i + 1 < text.length, text.character(at: i + 1) == 10 { return i + 1 }
            i += 1
        }
        return i
    }

    private func previousWord(_ from: Int, big: Bool) -> Int {
        let text = buffer.text
        var i = from - 1
        while i > 0, kind(text.character(at: i), big) == 0 {
            if text.character(at: i) == 10, text.character(at: i - 1) == 10 { return i }
            i -= 1
        }
        guard i > 0 else { return 0 }
        let start = kind(text.character(at: i), big)
        while i > 0, kind(text.character(at: i - 1), big) == start { i -= 1 }
        return i
    }

    private func wordEnd(_ from: Int, big: Bool) -> Int {
        let text = buffer.text
        var i = from + 1
        while i < text.length, kind(text.character(at: i), big) == 0 { i += 1 }
        guard i < text.length else { return max(0, text.length - 1) }
        let start = kind(text.character(at: i), big)
        while i + 1 < text.length, kind(text.character(at: i + 1), big) == start { i += 1 }
        return i
    }

    private func wordRange(at: Int, big: Bool, around: Bool) -> NSRange {
        let text = buffer.text
        guard at < text.length, text.character(at: at) != 10 else { return NSRange(location: at, length: 0) }
        let start = kind(text.character(at: at), big)
        func same(_ i: Int) -> Bool { text.character(at: i) != 10 && kind(text.character(at: i), big) == start }
        var low = at, high = at + 1
        while low > 0, same(low - 1) { low -= 1 }
        while high < text.length, same(high) { high += 1 }
        if around {
            func space(_ i: Int) -> Bool { text.character(at: i) == 32 || text.character(at: i) == 9 }
            let before = high
            while high < text.length, space(high) { high += 1 }
            if high == before { while low > 0, space(low - 1) { low -= 1 } }
        }
        return NSRange(location: low, length: high - low)
    }

    private func isEmptyLine(_ start: Int) -> Bool {
        firstNonBlank(start) == lineEnd(start)
    }

    private func paragraph(from: Int, forward: Bool) -> Int {
        let length = buffer.text.length
        var line = lineStart(from)
        var sawText = false
        while true {
            if forward {
                if lineEnd(line) >= length { return length }
                line = lineEnd(line) + 1
            } else {
                if line == 0 { return 0 }
                line = lineStart(line - 1)
            }
            if !isEmptyLine(line) { sawText = true } else if sawText || !isEmptyLine(lineStart(from)) { return line }
        }
    }

    private func paragraphRange(at: Int, around: Bool) -> NSRange {
        let length = buffer.text.length
        var low = lineStart(at), high = lineStart(at)
        let empty = isEmptyLine(low)
        while low > 0, isEmptyLine(lineStart(low - 1)) == empty { low = lineStart(low - 1) }
        while lineEnd(high) < length, isEmptyLine(lineEnd(high) + 1) == empty { high = lineEnd(high) + 1 }
        if around {
            while lineEnd(high) < length, isEmptyLine(lineEnd(high) + 1) != empty { high = lineEnd(high) + 1 }
        }
        return lines(from: low, to: high)
    }

    private func quoteRange(at: Int, quote: unichar, around: Bool) -> NSRange? {
        let text = buffer.text
        let start = lineStart(at), end = lineEnd(at)
        let marks = (start..<end).filter { text.character(at: $0) == quote && !($0 > start && text.character(at: $0 - 1) == 92) }
        for pair in stride(from: 0, to: marks.count - 1, by: 2) where at <= marks[pair + 1] {
            let open = marks[pair], close = marks[pair + 1]
            return around ? NSRange(location: open, length: close - open + 1) : NSRange(location: open + 1, length: close - open - 1)
        }
        return nil
    }

    private func blockRange(at: Int, open: Character, close: Character, around: Bool) -> NSRange? {
        let text = buffer.text
        let opening = String(open).utf16.first!, closing = String(close).utf16.first!
        guard at < text.length else { return nil }
        var depth = 0, low = at
        while low >= 0 {
            let c = text.character(at: low)
            if c == closing && low != at { depth += 1 }
            if c == opening { if depth == 0 { break }; depth -= 1 }
            low -= 1
        }
        guard low >= 0, let high = partner(of: low, opening, closing, step: 1) else { return nil }
        return around ? NSRange(location: low, length: high - low + 1) : NSRange(location: low + 1, length: high - low - 1)
    }

    private func partner(of at: Int, _ same: unichar, _ other: unichar, step: Int) -> Int? {
        let text = buffer.text
        var depth = 0, i = at + step
        while i >= 0, i < text.length {
            let c = text.character(at: i)
            if c == same { depth += 1 }
            if c == other { if depth == 0 { return i }; depth -= 1 }
            i += step
        }
        return nil
    }

    private func matchingBracket(from: Int) -> Int? {
        let text = buffer.text
        let pairs: [(unichar, unichar)] = [(40, 41), (91, 93), (123, 125)]
        var i = from
        while i < lineEnd(from) {
            let c = text.character(at: i)
            for (open, close) in pairs {
                if c == open { return partner(of: i, open, close, step: 1) }
                if c == close { return partner(of: i, close, open, step: -1) }
            }
            i += 1
        }
        return nil
    }

    private func findCharacter(_ kind: Character, _ target: unichar, count: Int) -> Motion? {
        let text = buffer.text
        let forward = kind.isLowercase, before = kind == "t" || kind == "T"
        var i = cursor
        for n in 0..<count {
            var j = forward ? i + 1 : i - 1
            // A repeated "t" must get past the character it stopped before.
            if before && n == 0 { j += forward ? 1 : -1 }
            while j >= lineStart(cursor), j < lineEnd(cursor), text.character(at: j) != target { j += forward ? 1 : -1 }
            guard j >= lineStart(cursor), j < lineEnd(cursor) else { return nil }
            i = j
        }
        if before { i += forward ? -1 : 1 }
        return Motion(target: i, inclusive: forward)
    }
}
