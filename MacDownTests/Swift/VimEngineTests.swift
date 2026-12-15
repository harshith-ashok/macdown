import XCTest
@testable import MacDown

private final class MemoryBuffer: VimBuffer {
    var string = NSMutableString()
    var text: NSString { string }
    var selection = NSRange(location: 0, length: 0)
    var clipboard = ""
    private var history: [(String, NSRange)] = [], future: [(String, NSRange)] = []
    func replace(_ range: NSRange, with new: String) {
        history.append((string as String, selection)); future = []
        string.replaceCharacters(in: range, with: new)
        selection = NSRange(location: range.location + (new as NSString).length, length: 0)
    }
    func undo() { guard let last = history.popLast() else { return }; future.append((string as String, selection)); string.setString(last.0); selection = last.1 }
    func redo() { guard let last = future.popLast() else { return }; history.append((string as String, selection)); string.setString(last.0); selection = last.1 }
}

final class VimEngineTests: XCTestCase {
    /// `|` marks the cursor. `keys` may hold <Esc>, <CR>, <BS> and <C-r>. Typed text
    /// in insert mode goes into the buffer, as the text view would do it.
    @discardableResult
    private func run(_ marked: String, _ keys: String, file: StaticString = #filePath, line: UInt = #line) -> String {
        let buffer = MemoryBuffer()
        let at = (marked as NSString).range(of: "|").location
        buffer.string.setString(marked.replacingOccurrences(of: "|", with: ""))
        buffer.selection = NSRange(location: at, length: 0)
        let engine = VimEngine(buffer: buffer)
        var rest = Substring(keys)
        while !rest.isEmpty {
            var key = String(rest.removeFirst())
            if key == "<", let end = rest.firstIndex(of: ">"), ["Esc", "CR", "BS", "C-r"].contains(String(rest[..<end])) {
                key = "<\(rest[..<end])>"
                rest = rest[rest.index(after: end)...]
            }
            if !engine.handle(key) { buffer.replace(buffer.selection, with: key == "<CR>" ? "\n" : key) }
        }
        let result = buffer.string.mutableCopy() as! NSMutableString
        result.insert("|", at: buffer.selection.location)
        return result as String
    }

    private func check(_ before: String, _ keys: String, _ after: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(run(before, keys), after, "keys \(keys) on \(before.debugDescription)", file: file, line: line)
    }

    func testMotions() {
        check("|one two, three", "w", "one |two, three")
        check("|one two, three", "3w", "one two, |three")
        check("|one two, three", "e", "on|e two, three")
        check("one two|, three", "b", "one |two, three")
        check("|one two", "$", "one tw|o")
        check("  one t|wo", "^", "  |one two")
        check("ab|cd\nx\nefgh", "jj", "abcd\nx\nef|gh")
        check("one\ntwo\nthr|ee", "gg", "|one\ntwo\nthree")
        check("|one\ntwo\nthree", "G", "one\ntwo\n|three")
        check("|one\ntwo\nthree", "2G", "one\n|two\nthree")
        check("|a.b.c", "f.;", "a.b|.c")
        check("|foo(a, (b))", "%", "foo(a, (b)|)")
        check("|a\nb\n\nc", "}", "a\nb\n|\nc")
    }

    func testDeleteChangeAndYank() {
        check("|one two three", "dw", "|two three")
        check("one |two", "dw", "one| ")
        check("|one two three", "2dw", "|three")
        check("|one two", "cwuno<Esc>", "un|o two")
        check("one\nt|wo\nthree", "dd", "one\n|three")
        check("one\ntw|o", "dd", "|one")
        check("|a\nb\nc", "2dd", "|c")
        check("a|bc def", "D", "|a")
        check("on|e two", "ciwX<Esc>", "|X two")
        check("say \"he|llo\" now", "ci\"bye<Esc>", "say \"by|e\" now")
        check("f(a, |b) end", "di(", "f(|) end")
        check("|one\ntwo", "yyp", "one\n|one\ntwo")
        check("one\n|two", "yyp", "one\ntwo\n|two")
        check("|one\ntwo", "ddp", "two\n|one")
        check("|ab", "xp", "b|a")
        check("|one two", "dt ", "| two")
        check("|one two", "d$", "|")
        check("a\n|b\nc", "dj", "|a")
    }

    func testInsertCommands() {
        check("a|bc", "iX<Esc>", "a|Xbc")
        check("a|bc", "aX<Esc>", "ab|Xc")
        check("  a|bc", "I-<Esc>", "  |-abc")
        check("a|bc\nd", "A!<Esc>", "abc|!\nd")
        check("  one|", "otwo<Esc>", "  one\n  tw|o")
        check("on|e", "Ozero<Esc>", "zer|o\none")
    }

    func testOtherEdits() {
        check("|one\n  two", "J", "one| two")
        check("|abc", "rz", "|zbc")
        check("|abc", "3~", "AB|C")
        check("|a\nb", ">j", "    |a\n    b")
        check("    |a", "<<", "|a")
        check("|one two", "dwu", "|one two")
        check("|one two", "dwu<C-r>", "|two")
    }

    func testRepeat() {
        check("|one two three", "dw.", "|three")
        check("|one two", "cwX<Esc>w.", "X |X")
        check("|a\nb\nc", "A;<Esc>j.j.", "a;\nb;\nc|;")
        check("|abcd", "x..", "|d")
    }

    func testVisual() {
        check("|one two", "vllld", "|two")
        check("one\n|two\nthree", "Vd", "one\n|three")
        check("|one two", "ved", "| two")
        check("on|e two", "viwc1<Esc>", "|1 two")
        check("|a\nb\nc", "Vjy2jp", "a\nb\nc\n|a\nb")
    }

    func testSearchAndCommands() {
        check("|one two One", "/one<CR>", "one two |One")
        check("|one two one", "/two<CR>", "one |two one")
        check("|x foo y foo", "*", "x foo y foo".replacingOccurrences(of: "x", with: "|x"))
        check("|a foo b foo", "w*", "a foo b |foo")
        check("|1\n2\n3", ":3<CR>", "1\n2\n|3")
        let buffer = MemoryBuffer()
        let engine = VimEngine(buffer: buffer)
        var commands: [VimFileCommand] = []
        engine.onFileCommand = { commands.append($0) }
        for key in [":", "w", "<CR>", ":", "w", "q", "<CR>", ":", "q", "<CR>"] { engine.handle(key) }
        XCTAssertEqual(commands, [.save, .saveAndClose, .close])
    }

    func testEmptyTextAndEmojiDoNotBreak() {
        for keys in ["x", "dd", "dw", "cw<Esc>", "p", "J", "%", "diw", "jklh", "gg", "G", "u", ".", "D", "~", "rz"] {
            run("|", keys)
        }
        check("|😀a", "x", "|a")
        check("|😀a", "l", "😀|a")
    }
}
