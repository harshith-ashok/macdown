import AppKit

/// Colours of the "Studio" editor theme. With no theme chosen they match the
/// Studio preview style and follow light and dark mode. With a theme from
/// `config.yaml` they come from the theme, so both panes match. All are solid.
@objc(MPStudioPalette)
final class StudioPalette: NSObject {
    @objc let paper: NSColor
    @objc let line: NSColor
    let ink, inkSoft, inkFaint, surface, accent, link, heading, codeInk, mark, selection: NSColor
    /// Set when the theme is only light or only dark: the window has to match it.
    @objc let windowAppearance: NSAppearance?

    private struct Colors {
        var paper, ink, inkSoft, inkFaint, surface, line, accent, link, heading, codeInk, mark, selection: NSColor
    }

    private static func hex(_ value: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    private static let studioLight = Colors(
        paper: hex(0xFAF9F5), ink: hex(0x1F1E1B), inkSoft: hex(0x66645D), inkFaint: hex(0xA5A298),
        surface: hex(0xF0EEE6), line: hex(0xE6E3D9), accent: hex(0xA84B2F), link: hex(0xA84B2F),
        heading: hex(0x1F1E1B), codeInk: hex(0x8C3B22), mark: hex(0xF6E3A1), selection: hex(0xF0DCCF))
    private static let studioDark = Colors(
        paper: hex(0x262624), ink: hex(0xE9E6DE), inkSoft: hex(0xADA99F), inkFaint: hex(0x77746B),
        surface: hex(0x1F1F1D), line: hex(0x3E3D39), accent: hex(0xE08E70), link: hex(0xE08E70),
        heading: hex(0xE9E6DE), codeInk: hex(0xECA58B), mark: hex(0x6B5A1E), selection: hex(0x57433A))

    private static func colors(_ variant: ThemeVariant) -> Colors {
        let ink = variant.editor.text
        func token(_ name: String) -> ThemeColor? { variant.tokens[name]?.color }
        let accent = token("list") ?? token("link") ?? variant.editor.caret
        return Colors(
            paper: variant.editor.background.nsColor, ink: ink.nsColor,
            inkSoft: ink.withAlpha(0.72).nsColor, inkFaint: ink.withAlpha(0.42).nsColor,
            surface: (variant.editor.lineHighlight ?? ink.withAlpha(0.06)).nsColor,
            line: ink.withAlpha(0.14).nsColor, accent: accent.nsColor,
            link: (token("link") ?? accent).nsColor, heading: (token("heading") ?? ink).nsColor,
            codeInk: (token("code") ?? ink).nsColor, mark: ink.withAlpha(0.15).nsColor,
            selection: variant.editor.selection.nsColor)
    }

    /// - Parameter theme: The theme from `config.yaml`, or nil for Studio's own colours.
    init(theme: Theme?) {
        let light: Colors, dark: Colors
        switch theme?.appearance {
        case nil:
            (light, dark) = (Self.studioLight, Self.studioDark)
            windowAppearance = nil
        case .both?:
            (light, dark) = (Self.colors(theme!.variant(isDark: false)), Self.colors(theme!.variant(isDark: true)))
            windowAppearance = nil
        case let appearance?:
            light = Self.colors(theme!.variant(isDark: appearance == .dark))
            dark = light
            windowAppearance = NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)
        }
        func pick(_ key: KeyPath<Colors, NSColor>) -> NSColor {
            let first = light[keyPath: key], second = dark[keyPath: key]
            return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? second : first }
        }
        paper = pick(\.paper); ink = pick(\.ink); inkSoft = pick(\.inkSoft); inkFaint = pick(\.inkFaint)
        surface = pick(\.surface); line = pick(\.line); accent = pick(\.accent); link = pick(\.link)
        heading = pick(\.heading); codeInk = pick(\.codeInk); mark = pick(\.mark); selection = pick(\.selection)
        super.init()
    }

    /// The colours for the theme that is active now.
    @objc static func current() -> StudioPalette { StudioPalette(theme: ThemeService.shared.currentTheme()) }

    /// True for the theme name that selects the live styler.
    @objc static func isStudioTheme(_ name: String?) -> Bool { name == "Studio" }
}

/// Styles Markdown source as you type: sized headings, faded syntax markers,
/// monospaced code, hanging list indents. The text itself is never changed.
///
/// Only the edited paragraphs are restyled. The whole document is restyled only
/// when a code fence, math block or front matter delimiter changes, because
/// that changes the meaning of every line after it.
@objc(MPMarkdownStyler)
final class MarkdownStyler: NSObject, NSTextStorageDelegate {
    private weak var textView: NSTextView?
    private let fonts: Fonts
    @objc let palette: StudioPalette
    private let lineSpacing: CGFloat
    private var delimiters: [String] = []

    @objc convenience init(textView: NSTextView, font: NSFont, lineSpacing: CGFloat) {
        self.init(textView: textView, font: font, lineSpacing: lineSpacing, palette: .current())
    }

    init(textView: NSTextView, font: NSFont, lineSpacing: CGFloat, palette: StudioPalette) {
        self.palette = palette
        self.textView = textView
        self.fonts = Fonts(base: font)
        self.lineSpacing = lineSpacing
        super.init()
    }

    // MARK: Attach and detach

    @objc func attach() {
        guard let textView = textView, let storage = textView.textStorage else { return }
        storage.delegate = self
        textView.insertionPointColor = palette.accent
        textView.selectedTextAttributes = [.backgroundColor: palette.selection]
        textView.backgroundColor = palette.paper
        textView.textColor = palette.ink
        textView.typingAttributes = baseAttributes
        restyleAll()
    }

    /// Leaves plain text behind, ready for another highlighter.
    @objc func detach() {
        guard let textView = textView, let storage = textView.textStorage else { return }
        if storage.delegate === self { storage.delegate = nil }
        textView.insertionPointColor = .textColor
        textView.selectedTextAttributes = [.backgroundColor: NSColor.selectedTextBackgroundColor]
        let everything = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        for key: NSAttributedString.Key in [.backgroundColor, .strikethroughStyle, .paragraphStyle] {
            storage.removeAttribute(key, range: everything)
        }
        storage.endEditing()
    }

    @objc func restyleAll() {
        guard let storage = textView?.textStorage else { return }
        let text = storage.string as NSString
        delimiters = Self.delimiterLines(in: text)
        storage.beginEditing()
        style(storage, in: NSRange(location: 0, length: text.length))
        storage.endEditing()
    }

    func textStorage(_ storage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        // Restyling during input method composition would drop its underline.
        guard editedMask.contains(.editedCharacters), textView?.hasMarkedText() != true else { return }
        let text = storage.string as NSString
        var range = text.paragraphRange(for: editedRange)
        let found = Self.delimiterLines(in: text)
        if found != delimiters {
            delimiters = found
            range = NSRange(location: range.location, length: text.length - range.location)
        }
        style(storage, in: range)
    }

    // MARK: Block structure

    enum LineKind: Equatable {
        case text, frontMatter, fenceDelimiter, code, mathDelimiter, math
    }

    /// Lines that open or close a multi-line block.
    static func delimiterLines(in text: NSString) -> [String] {
        var found: [String] = []
        scan(text) { _, line, kind in
            if kind == .fenceDelimiter || kind == .mathDelimiter || (kind == .frontMatter && line.hasPrefix("---")) {
                found.append(line.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        return found
    }

    /// Calls `body` with every line and the kind of block it belongs to.
    static func scan(_ text: NSString, body: (NSRange, String, LineKind) -> Void) {
        var location = 0
        var fence: (character: Character, count: Int)?
        var inMath = false
        var inFrontMatter = false
        while location < text.length {
            let range = text.lineRange(for: NSRange(location: location, length: 0))
            let line = text.substring(with: range)
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            var kind = LineKind.text

            if let open = fence {
                if trimmed.count >= open.count, trimmed.allSatisfy({ $0 == open.character }) {
                    fence = nil
                    kind = .fenceDelimiter
                } else {
                    kind = .code
                }
            } else if inMath {
                if trimmed.hasSuffix("$$") { inMath = false; kind = .mathDelimiter } else { kind = .math }
            } else if inFrontMatter {
                kind = .frontMatter
                if trimmed == "---" || trimmed == "..." { inFrontMatter = false }
            } else if location == 0, trimmed == "---" {
                inFrontMatter = true
                kind = .frontMatter
            } else if let marker = trimmed.first, marker == "`" || marker == "~" {
                let count = trimmed.prefix(while: { $0 == marker }).count
                // A backtick fence cannot have a backtick in its info string.
                if count >= 3, marker == "~" || !trimmed.dropFirst(count).contains("`") {
                    fence = (marker, count)
                    kind = .fenceDelimiter
                }
            } else if trimmed == "$$" {
                inMath = true
                kind = .mathDelimiter
            }

            body(range, line, kind)
            location = NSMaxRange(range)
        }
    }

    // MARK: Styling

    private struct Fonts {
        let base: NSFont
        let bold: NSFont
        let mono: NSFont

        init(base: NSFont) {
            self.base = base
            bold = NSFontManager.shared.convert(base, toHaveTrait: .boldFontMask)
            mono = NSFont.monospacedSystemFont(ofSize: (base.pointSize * 0.86).rounded(), weight: .regular)
        }

        func heading(_ level: Int) -> NSFont {
            let scale: [CGFloat] = [1.75, 1.42, 1.2, 1.08, 1.0, 1.0]
            return NSFontManager.shared.convert(bold, toSize: (base.pointSize * scale[level - 1]).rounded())
        }
    }

    private var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: fonts.base, .foregroundColor: palette.ink, .paragraphStyle: paragraph()]
    }

    private func paragraph(headIndent: CGFloat = 0, before: CGFloat = 0) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.headIndent = headIndent
        style.paragraphSpacingBefore = before
        return style
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // Patterns are constants, covered by tests.
        try! NSRegularExpression(pattern: pattern)
    }

    private static let heading = regex("^ {0,3}(#{1,6})(?=\\s|$)")
    private static let quote = regex("^ {0,3}(?:> ?)+")
    private static let list = regex("^\\s*([-*+]|\\d{1,9}[.)])\\s+(?:(\\[[ xX]\\])\\s+)?")
    private static let rule = regex("^ {0,3}([-*_])(?:\\s*\\1){2,}\\s*$")
    private static let setext = regex("^ {0,3}=+\\s*$")
    private static let codeSpan = regex("(?<!`)(`+)(?!`)(.+?)(?<!`)\\1(?!`)")
    private static let mathSpan = regex("(?<![\\\\$\\w])\\$(?=[^\\s$])[^$\\n]*?[^\\s$\\\\]\\$(?![$\\w])")
    private static let strong = regex("(\\*\\*|__)(?=\\S)(.+?)(?<=\\S)\\1")
    private static let emphasis = regex("(?<![*\\w\\\\])(\\*)(?![\\s*])(.+?)(?<![\\s*\\\\])\\*(?![*\\w])|(?<![_\\w\\\\])(_)(?![\\s_])(.+?)(?<![\\s_\\\\])_(?![_\\w])")
    private static let strike = regex("(~~)(?=\\S)(.+?)(?<=\\S)~~")
    private static let highlight = regex("(==)(?=\\S)(.+?)(?<=\\S)==")
    private static let link = regex("(!?\\[)([^\\]\\n]*)(\\]\\([^)\\n]*\\)|\\]\\[[^\\]\\n]*\\])")
    private static let autolink = regex("<?\\bhttps?://[^\\s<>()]+>?")
    private static let comment = regex("<!--.*?-->")

    private func style(_ storage: NSTextStorage, in target: NSRange) {
        guard target.length > 0 else { return }
        Self.scan(storage.string as NSString) { range, line, kind in
            guard NSIntersectionRange(range, target).length > 0 else { return }
            storage.setAttributes(baseAttributes, range: range)
            switch kind {
            case .code:
                storage.addAttributes([.font: fonts.mono, .backgroundColor: palette.surface], range: range)
            case .math:
                storage.addAttributes([.font: fonts.mono, .foregroundColor: palette.inkSoft], range: range)
            case .fenceDelimiter:
                storage.addAttributes([.font: fonts.mono, .foregroundColor: palette.inkFaint,
                                       .backgroundColor: palette.surface], range: range)
            case .mathDelimiter, .frontMatter:
                storage.addAttributes([.font: fonts.mono, .foregroundColor: palette.inkFaint], range: range)
            case .text:
                styleText(storage, line: line, at: range.location)
            }
        }
    }

    /// Styles one line outside code blocks. Ranges from the regexes are relative
    /// to the line; `offset` moves them into the document.
    private func styleText(_ storage: NSTextStorage, line: String, at offset: Int) {
        let ns = line as NSString
        var content = NSRange(location: 0, length: ns.length)
        while content.length > 0, ns.character(at: content.length - 1) == 10 || ns.character(at: content.length - 1) == 13 {
            content.length -= 1
        }
        guard content.length > 0 else { return }

        func shifted(_ range: NSRange) -> NSRange { NSRange(location: range.location + offset, length: range.length) }
        func add(_ attributes: [NSAttributedString.Key: Any], _ range: NSRange) {
            guard range.location != NSNotFound, range.length > 0 else { return }
            storage.addAttributes(attributes, range: shifted(range))
        }
        func fade(_ range: NSRange) { add([.foregroundColor: palette.inkFaint], range) }
        func first(_ regex: NSRegularExpression) -> NSTextCheckingResult? { regex.firstMatch(in: line, range: content) }
        let whole = NSRange(location: offset, length: ns.length)

        if first(Self.rule) != nil || first(Self.setext) != nil {
            fade(content)
            return
        }

        var baseFont = fonts.base
        if let match = first(Self.heading) {
            let level = match.range(at: 1).length
            baseFont = fonts.heading(level)
            storage.addAttributes([.font: baseFont,
                                   .paragraphStyle: paragraph(before: level < 3 ? 10 : 6)], range: whole)
            add([.foregroundColor: level > 4 ? palette.inkSoft : palette.heading], content)
            fade(match.range(at: 1))
        } else if let match = first(Self.quote) {
            let prefix = ns.substring(with: match.range)
            let indent = (prefix as NSString).size(withAttributes: [.font: fonts.base]).width
            storage.addAttribute(.paragraphStyle, value: paragraph(headIndent: indent), range: whole)
            add([.foregroundColor: palette.inkSoft], content)
            add([.foregroundColor: palette.accent], match.range)
        } else if let match = first(Self.list) {
            let prefix = ns.substring(with: match.range)
            let indent = (prefix as NSString).size(withAttributes: [.font: fonts.base]).width
            storage.addAttribute(.paragraphStyle, value: paragraph(headIndent: indent), range: whole)
            add([.foregroundColor: palette.accent], match.range(at: 1))
            let box = match.range(at: 2)
            if box.location != NSNotFound {
                add([.font: fonts.mono, .foregroundColor: palette.accent], box)
                if ns.substring(with: box).lowercased() == "[x]" {
                    let rest = NSRange(location: NSMaxRange(match.range), length: NSMaxRange(content) - NSMaxRange(match.range))
                    add([.foregroundColor: palette.inkSoft], rest)
                }
            }
        } else if line.hasPrefix("|") {
            // Monospaced so that the columns line up.
            baseFont = fonts.mono
            add([.font: fonts.mono], content)
        }

        styleInline(line, content: content, font: baseFont, add: add, fade: fade)
    }

    private func styleInline(_ line: String, content: NSRange, font: NSFont,
                             add: ([NSAttributedString.Key: Any], NSRange) -> Void,
                             fade: (NSRange) -> Void) {
        // Code and math first; Markdown inside them is literal.
        var literal: [NSRange] = []
        func isLiteral(_ range: NSRange) -> Bool { literal.contains { NSIntersectionRange($0, range).length > 0 } }

        for match in Self.codeSpan.matches(in: line, range: content) {
            literal.append(match.range)
            add([.font: fonts.mono, .foregroundColor: palette.codeInk,
                 .backgroundColor: palette.surface], match.range)
            let ticks = match.range(at: 1).length
            fade(NSRange(location: match.range.location, length: ticks))
            fade(NSRange(location: NSMaxRange(match.range) - ticks, length: ticks))
        }
        for match in Self.mathSpan.matches(in: line, range: content) where !isLiteral(match.range) {
            literal.append(match.range)
            add([.font: fonts.mono, .foregroundColor: palette.inkSoft], match.range)
        }
        for match in Self.comment.matches(in: line, range: content) where !isLiteral(match.range) {
            literal.append(match.range)
            fade(match.range)
        }

        for match in Self.link.matches(in: line, range: content) where !isLiteral(match.range(at: 1)) {
            fade(match.range(at: 1))
            add([.foregroundColor: palette.link], match.range(at: 2))
            fade(match.range(at: 3))
            literal.append(match.range(at: 3))
        }
        for match in Self.autolink.matches(in: line, range: content) where !isLiteral(match.range) {
            add([.foregroundColor: palette.link], match.range)
            literal.append(match.range)
        }

        /// The inner text gets `attributes`; the markers on both sides fade.
        func wrapped(_ match: NSTextCheckingResult, marker: Int, _ attributes: [NSAttributedString.Key: Any]) {
            let range = match.range
            let open = NSRange(location: range.location, length: marker)
            let close = NSRange(location: NSMaxRange(range) - marker, length: marker)
            guard !isLiteral(open), !isLiteral(close) else { return }
            add(attributes, NSRange(location: NSMaxRange(open), length: range.length - marker * 2))
            fade(open)
            fade(close)
        }

        let manager = NSFontManager.shared
        let bold = manager.convert(font, toHaveTrait: .boldFontMask)
        for match in Self.strong.matches(in: line, range: content) {
            wrapped(match, marker: 2, [.font: bold])
        }
        for match in Self.emphasis.matches(in: line, range: content) {
            // Inside bold text, emphasis keeps the weight.
            let inStrong = Self.strong.matches(in: line, range: content)
                .contains { NSIntersectionRange($0.range, match.range).length == match.range.length }
            wrapped(match, marker: 1, [.font: manager.convert(inStrong ? bold : font, toHaveTrait: .italicFontMask)])
        }
        for match in Self.strike.matches(in: line, range: content) {
            wrapped(match, marker: 2, [.strikethroughStyle: NSUnderlineStyle.single.rawValue,
                                       .foregroundColor: palette.inkSoft])
        }
        for match in Self.highlight.matches(in: line, range: content) {
            wrapped(match, marker: 2, [.backgroundColor: palette.mark])
        }
    }
}
