import Foundation

/// The line that closes a block when Return is pressed after the line that opens
/// it: a code fence, a `$$` math block or an HTML comment.
@objc(MPBlockCloser)
final class BlockCloser: NSObject {
    /// What to insert at the cursor, and where the cursor goes within it (UTF-16).
    @objc let insertion: String
    @objc let caretOffset: Int

    private init(prefix: String, closer: String) {
        insertion = "\n" + prefix + "\n" + prefix + closer
        caretOffset = 1 + prefix.utf16.count
    }

    /// Nil when Return at `location` (UTF-16) should only add a line.
    @objc(closerForText:location:)
    static func closer(in text: String, at location: Int) -> BlockCloser? {
        let ns = text as NSString
        guard location >= 0, location <= ns.length else { return nil }
        let line = ns.lineRange(for: NSRange(location: location, length: 0))
        let rest = ns.substring(with: NSRange(location: location, length: NSMaxRange(line) - location))
        guard rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        let typed = ns.substring(with: NSRange(location: line.location, length: location - line.location))
        // Indentation and block quote markers are repeated on the new lines.
        let prefix = String(typed.prefix(while: { $0 == " " || $0 == "\t" || $0 == ">" }))
        let content = typed.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        // Inside a code block these are only text.
        guard openBlock(in: ns.substring(to: line.location)) == nil else { return nil }

        if let fence = fence(in: content) {
            // Unclosed, or the next fence of this kind opens a block of its own,
            // so what looks like our closer belongs to that one.
            let after = ns.substring(from: NSMaxRange(line)).components(separatedBy: "\n")
            let next = after.lazy.compactMap { Self.fence(in: Self.stripped($0)) }
                .first { $0.marker == fence.marker && $0.count >= fence.count }
            guard openBlock(in: text) != nil || next?.info == true else { return nil }
            return BlockCloser(prefix: prefix, closer: String(repeating: fence.marker, count: fence.count))
        }
        if content == "$$" {
            return openBlock(in: text) == "$" ? BlockCloser(prefix: prefix, closer: "$$") : nil
        }
        if content.hasSuffix("<!--") {
            let after = ns.substring(from: location)
            let close = after.range(of: "-->"), open = after.range(of: "<!--")
            if let close = close, open.map({ close.lowerBound < $0.lowerBound }) ?? true { return nil }
            return BlockCloser(prefix: prefix, closer: "-->")
        }
        return nil
    }

    private static func stripped(_ line: String) -> String {
        String(line.drop(while: { $0 == " " || $0 == "\t" || $0 == ">" })).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func fence(in content: String) -> (marker: Character, count: Int, info: Bool)? {
        guard let marker = content.first, marker == "`" || marker == "~" else { return nil }
        let count = content.prefix(while: { $0 == marker }).count
        let info = content.dropFirst(count)
        // A backtick fence cannot have a backtick in its info string.
        guard count >= 3, marker == "~" || !info.contains("`") else { return nil }
        return (marker, count, !info.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    /// The marker of the block still open at the end of `text`: a fence character, "$" or nil.
    private static func openBlock(in text: String) -> Character? {
        var open: (marker: Character, count: Int)?
        var math = false
        for line in text.components(separatedBy: "\n") {
            let content = stripped(line)
            if let current = open {
                if content.count >= current.count, content.allSatisfy({ $0 == current.marker }) { open = nil }
            } else if math {
                if content.hasSuffix("$$") { math = false }
            } else if let found = fence(in: content) {
                open = (found.marker, found.count)
            } else if content == "$$" {
                math = true
            }
        }
        return open?.marker ?? (math ? "$" : nil)
    }
}
