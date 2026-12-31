import AppKit

enum MarkdownInlineStyle: CaseIterable, Hashable {
    case bold
    case italic
    case underline
    case strikethrough

    var markerPairs: [(opening: String, closing: String)] {
        switch self {
        case .bold: [("**", "**"), ("__", "__")]
        case .italic: [("*", "*"), ("_", "_")]
        case .underline: [("<u>", "</u>")]
        case .strikethrough: [("~~", "~~")]
        }
    }

    var markers: (opening: String, closing: String) {
        markerPairs[0]
    }

    var trait: InlineTraits {
        switch self {
        case .bold: .bold
        case .italic: .italic
        case .underline: .underline
        case .strikethrough: .strikethrough
        }
    }
}

enum HiddenSyntaxKind: Int {
    case style
    case heading
    /// Link syntax, code backticks and backslash escapes.
    case other
}

/// Live styling for the small Markdown subset BetterTot supports: ATX headings,
/// fenced code blocks, `**bold**`, `*italic*`, `~~strike~~`, `<u>underline</u>`,
/// inline code, `[label](https://…)` links, bare web links and backslash escapes.
/// Emphasis follows CommonMark delimiter-run rules, so `snake_case` and URLs stay
/// literal and nested styles combine instead of replacing each other.
enum MarkdownStyling {
    static let hiddenSyntaxAttribute = NSAttributedString.Key(
        "BetterTotHiddenMarkdownSyntax"
    )
    /// The `HiddenSyntaxKind` of hidden characters.
    static let hiddenSyntaxKindAttribute = NSAttributedString.Key("BetterTotHiddenSyntaxKind")
    /// The `InlineTraits` of a character, as their raw value.
    static let inlineStylesAttribute = NSAttributedString.Key("BetterTotInlineStyles")
    /// Marks inline code; `MarkdownLayoutManager` draws its background.
    static let inlineCodeAttribute = NSAttributedString.Key("BetterTotInlineCode")

    /// Styles the whole text and returns its fenced code blocks, which `update`
    /// needs to find out what the next edit changed.
    @discardableResult
    static func apply(
        to text: NSMutableAttributedString,
        baseFont: NSFont,
        tintColor: NSColor
    ) -> [NSRange] {
        let renderer = MarkdownRenderer(text: text, baseFont: baseFont, tintColor: tintColor)
        let blocks = renderer.codeBlocks()
        renderer.render(NSRange(location: 0, length: text.length), codeBlocks: blocks)
        return blocks
    }

    /// Restyles the edited lines, plus any lines that entered or left a fenced
    /// code block because of the edit.
    static func update(
        _ text: NSMutableAttributedString,
        after edit: TextEdit,
        previousCodeBlocks: [NSRange],
        baseFont: NSFont,
        tintColor: NSColor
    ) -> [NSRange] {
        let renderer = MarkdownRenderer(text: text, baseFont: baseFont, tintColor: tintColor)
        let blocks = renderer.codeBlocks()
        let previous = previousCodeBlocks.map(edit.adjusting)

        var first = 0
        while first < min(previous.count, blocks.count), previous[first] == blocks[first] {
            first += 1
        }
        var trailing = 0
        while trailing < min(previous.count, blocks.count) - first,
              previous[previous.count - 1 - trailing] == blocks[blocks.count - 1 - trailing] {
            trailing += 1
        }

        // One character on each side covers a line that the edit split or joined.
        var start = max(0, edit.range.location - 1)
        var end = min(text.length, NSMaxRange(edit.range) + 1)
        for block in previous[first..<(previous.count - trailing)]
            + blocks[first..<(blocks.count - trailing)] {
            start = min(start, block.location)
            end = max(end, min(text.length, NSMaxRange(block)))
        }
        let lines = text.mutableString.lineRange(
            for: NSRange(location: start, length: end - start)
        )
        renderer.render(lines, codeBlocks: blocks)
        return blocks
    }
}

/// A character edit: the range it occupies in the new text and how much longer
/// the text became.
struct TextEdit {
    var range: NSRange
    var lengthDelta: Int

    /// Where text at `other`, given in old coordinates, sits after this edit.
    func adjusting(_ other: NSRange) -> NSRange {
        let start = adjusting(other.location)
        return NSRange(location: start, length: max(0, adjusting(NSMaxRange(other)) - start))
    }

    /// Combines this edit with one that happened after it.
    func followed(by next: TextEdit) -> TextEdit {
        let moved = next.adjusting(range)
        return TextEdit(
            range: NSUnionRange(moved, next.range),
            lengthDelta: lengthDelta + next.lengthDelta
        )
    }

    private func adjusting(_ location: Int) -> Int {
        if location <= range.location { return location }
        let oldEnd = NSMaxRange(range) - lengthDelta
        return location >= oldEnd ? location + lengthDelta : NSMaxRange(range)
    }
}

/// Draws inline code on a rounded background that hugs the letters instead of
/// filling the whole line height.
final class MarkdownLayoutManager: NSLayoutManager {
    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        drawInlineCode(forGlyphRange: glyphsToShow, at: origin)
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
    }

    private func drawInlineCode(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        guard let textStorage else { return }
        let fullRange = NSRange(location: 0, length: textStorage.length)
        let end = NSMaxRange(characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil))
        var location = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil).location
        NSColor.labelColor.withAlphaComponent(0.08).setFill()
        while location < end {
            var range = NSRange()
            let isCode = textStorage.attribute(
                MarkdownStyling.inlineCodeAttribute,
                at: location,
                longestEffectiveRange: &range,
                in: fullRange
            ) != nil
            location = NSMaxRange(range)
            guard isCode,
                  let font = textStorage.attribute(.font, at: range.location, effectiveRange: nil)
                    as? NSFont else { continue }
            let codeGlyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            enumerateLineFragments(forGlyphRange: codeGlyphs) { line, _, container, lineGlyphs, _ in
                let glyphs = NSIntersectionRange(codeGlyphs, lineGlyphs)
                guard glyphs.length > 0 else { return }
                let bounds = self.boundingRect(forGlyphRange: glyphs, in: container)
                let baseline = line.minY + self.location(forGlyphAt: glyphs.location).y
                let box = NSRect(
                    x: bounds.minX - 1,
                    y: baseline - font.ascender - 0.5,
                    width: bounds.width + 2,
                    height: font.ascender - font.descender + 1
                ).offsetBy(dx: origin.x, dy: origin.y)
                NSBezierPath(roundedRect: box, xRadius: 3.5, yRadius: 3.5).fill()
            }
        }
    }
}

struct InlineTraits: OptionSet {
    let rawValue: UInt8

    static let bold = InlineTraits(rawValue: 1 << 0)
    static let italic = InlineTraits(rawValue: 1 << 1)
    static let underline = InlineTraits(rawValue: 1 << 2)
    static let strikethrough = InlineTraits(rawValue: 1 << 3)
    static let code = InlineTraits(rawValue: 1 << 4)
    static let link = InlineTraits(rawValue: 1 << 5)
    static let emphasis: InlineTraits = [.bold, .italic, .underline, .strikethrough]
}

private struct DelimiterRun {
    let character: unichar
    var start: Int
    var count: Int
    let originalCount: Int
    let canOpen: Bool
    let canClose: Bool
    let container: Int
}

private enum LineKind {
    case text
    case fence
    case code
}

final class MarkdownRenderer {
    private static let backslash: unichar = 0x5C
    private static let backtick: unichar = 0x60
    private static let asterisk: unichar = 0x2A
    private static let underscore: unichar = 0x5F
    private static let tilde: unichar = 0x7E
    private static let space: unichar = 0x20
    private static let tab: unichar = 0x09
    private static let hash: unichar = 0x23
    private static let objectReplacement: unichar = 0xFFFC
    private static let headingScales: [CGFloat] = [1.55, 1.4, 1.28, 1.18, 1.1, 1.05]
    private static let hiddenFont = NSFont.systemFont(ofSize: 0.01)
    private static let symbolCharacters = CharacterSet.punctuationCharacters.union(.symbols)
    private static let link = try! NSRegularExpression(
        pattern: #"\[([^\]\r\n]+)\]\((https?://(?:[^\s()]|\([^\s()]*\))+)\)"#,
        options: [.caseInsensitive]
    )
    private static let bareURL = try! NSRegularExpression(
        pattern: #"https?://[^\s<>\[\]`]+"#,
        options: [.caseInsensitive]
    )
    private static let underlineTag = try! NSRegularExpression(
        pattern: #"<u>(?=\S)(.+?)(?<=\S)</u>"#,
        options: [.caseInsensitive]
    )

    private let text: NSMutableAttributedString
    private let source: String
    private let string: NSString
    private let baseFont: NSFont
    private let tintColor: NSColor
    private var hidden: [(range: NSRange, kind: HiddenSyntaxKind)] = []
    private var fonts: [String: NSFont] = [:]

    init(text: NSMutableAttributedString, baseFont: NSFont, tintColor: NSColor) {
        self.text = text
        source = text.string
        string = source as NSString
        self.baseFont = baseFont
        self.tintColor = tintColor
    }

    /// Restyles `range`, which must cover whole lines.
    func render(_ range: NSRange, codeBlocks: [NSRange]) {
        guard range.length > 0 else { return }
        text.beginEditing()
        defer { text.endEditing() }
        for attribute in [
            NSAttributedString.Key.underlineStyle,
            .strikethroughStyle,
            .link,
            MarkdownStyling.hiddenSyntaxAttribute,
            MarkdownStyling.hiddenSyntaxKindAttribute,
            MarkdownStyling.inlineStylesAttribute,
            MarkdownStyling.inlineCodeAttribute,
        ] {
            text.removeAttribute(attribute, range: range)
        }
        text.addAttributes([
            .font: baseFont,
            .foregroundColor: NSColor.labelColor,
        ], range: range)

        let codeFont = codeFont(for: baseFont, bold: false)
        var blocks = codeBlocks[...]
        for line in lineRanges(in: range) where line.length > 0 {
            while let block = blocks.first, NSMaxRange(block) <= line.location {
                blocks.removeFirst()
            }
            switch kind(of: line, in: blocks.first) {
            case .fence:
                text.addAttributes([
                    .font: codeFont,
                    .foregroundColor: NSColor.tertiaryLabelColor,
                ], range: line)
            case .code:
                text.addAttribute(.font, value: codeFont, range: line)
            case .text:
                styleLine(line)
            }
        }
        for (range, kind) in hidden {
            text.addAttributes([
                .font: Self.hiddenFont,
                .foregroundColor: NSColor.clear,
                MarkdownStyling.hiddenSyntaxAttribute: true,
                MarkdownStyling.hiddenSyntaxKindAttribute: kind.rawValue,
            ], range: range)
            text.removeAttribute(.underlineStyle, range: range)
            text.removeAttribute(.strikethroughStyle, range: range)
            text.removeAttribute(.link, range: range)
        }
    }

    // MARK: - Blocks

    private func kind(of line: NSRange, in block: NSRange?) -> LineKind {
        guard let block, line.location >= block.location else { return .text }
        return line.location == block.location || NSMaxRange(line) == NSMaxRange(block)
            ? .fence
            : .code
    }

    private func lineRanges(in range: NSRange) -> [NSRange] {
        var lines: [NSRange] = []
        var location = range.location
        while location < NSMaxRange(range) {
            var lineEnd = 0
            var contentsEnd = 0
            string.getLineStart(
                nil,
                end: &lineEnd,
                contentsEnd: &contentsEnd,
                for: NSRange(location: location, length: 0)
            )
            lines.append(NSRange(location: location, length: contentsEnd - location))
            location = lineEnd
        }
        return lines
    }

    /// Fenced code blocks, from the start of the opening fence line to the end of
    /// the closing one. An unclosed fence is not a block, so typing three
    /// backticks does not turn the rest of the pad into code.
    func codeBlocks() -> [NSRange] {
        let fences = fenceLines()
        var blocks: [NSRange] = []
        var index = 0
        while index < fences.count {
            let opening = fences[index]
            guard let closing = fences[(index + 1)...].firstIndex(where: {
                $0.character == opening.character && $0.count >= opening.count && $0.isBare
            }) else {
                index += 1
                continue
            }
            blocks.append(NSUnionRange(opening.line, fences[closing].line))
            index = closing + 1
        }
        return blocks
    }

    /// Runs over the whole text on every edit, so it scans a raw buffer and only
    /// inspects lines that contain three backticks or tildes in a row.
    private func fenceLines() -> [(line: NSRange, character: unichar, count: Int, isBare: Bool)] {
        let length = string.length
        var buffer = [unichar](repeating: 0, count: length)
        string.getCharacters(&buffer, range: NSRange(location: 0, length: length))
        var fences: [(line: NSRange, character: unichar, count: Int, isBare: Bool)] = []
        var index = 2
        while index < length {
            let value = buffer[index]
            guard value == Self.backtick || value == Self.tilde,
                  buffer[index - 1] == value,
                  buffer[index - 2] == value else {
                index += 1
                continue
            }
            var lineStart = 0
            var contentsEnd = 0
            string.getLineStart(
                &lineStart,
                end: nil,
                contentsEnd: &contentsEnd,
                for: NSRange(location: index, length: 0)
            )
            let line = NSRange(location: lineStart, length: contentsEnd - lineStart)
            if let fence = fence(in: line) {
                fences.append((line, fence.character, fence.count, fence.isBare))
            }
            index = contentsEnd + 1
        }
        return fences
    }

    private func fence(in line: NSRange) -> (character: unichar, count: Int, isBare: Bool)? {
        let end = NSMaxRange(line)
        var index = line.location
        while index < end, index - line.location < 3, character(at: index) == Self.space {
            index += 1
        }
        guard index < end else { return nil }
        let marker = character(at: index)
        guard marker == Self.backtick || marker == Self.tilde else { return nil }
        let count = runLength(of: marker, from: index, end: end)
        guard count >= 3 else { return nil }
        var isBare = true
        for position in (index + count)..<end {
            let value = character(at: position)
            if marker == Self.backtick, value == Self.backtick { return nil }
            if !Self.isWhitespace(value) { isBare = false }
        }
        return (marker, count, isBare)
    }

    private func styleLine(_ line: NSRange) {
        let end = NSMaxRange(line)
        var inline = line
        var lineFont = baseFont

        var index = line.location
        while index < end, [Self.space, Self.tab].contains(character(at: index)) {
            index += 1
        }
        if index < end,
           character(at: index) == Self.objectReplacement,
           let attachment = text.attribute(.attachment, at: index, effectiveRange: nil)
            as? NSTextAttachment,
           let cell = attachment.attachmentCell as? CheckboxAttachmentCell,
           cell.isChecked,
           index + 1 < end {
            text.addAttribute(
                .foregroundColor,
                value: NSColor.secondaryLabelColor,
                range: NSRange(location: index + 1, length: end - index - 1)
            )
        }

        if let heading = headingPrefix(in: line) {
            lineFont = font(
                baseFont,
                bold: true,
                italic: false,
                size: round(baseFont.pointSize * Self.headingScales[heading.level - 1])
            )
            hidden.append((NSRange(location: line.location, length: heading.length), .heading))
            inline = NSRange(
                location: line.location + heading.length,
                length: line.length - heading.length
            )
            text.addAttribute(.font, value: lineFont, range: inline)
        }
        styleInline(inline, lineFont: lineFont)
    }

    private func headingPrefix(in line: NSRange) -> (level: Int, length: Int)? {
        let end = NSMaxRange(line)
        let level = runLength(of: Self.hash, from: line.location, end: end)
        guard (1...6).contains(level) else { return nil }
        var index = line.location + level
        guard index < end, Self.isSpaceOrTab(character(at: index)) else { return nil }
        while index < end, Self.isSpaceOrTab(character(at: index)) {
            index += 1
        }
        guard index < end else { return nil }
        return (level, index - line.location)
    }

    // MARK: - Inline

    private func styleInline(_ range: NSRange, lineFont: NSFont) {
        guard range.length > 0 else { return }
        let start = range.location
        let end = NSMaxRange(range)
        var traits = [InlineTraits](repeating: [], count: range.length)
        // Characters that can never act as Markdown syntax: escaped characters,
        // code spans, link syntax and URLs.
        var literal = [Bool](repeating: false, count: range.length)
        var containers = [Int](repeating: 0, count: range.length)
        var links: [(range: NSRange, url: URL)] = []

        func mark(_ range: NSRange, literal value: Bool = true) {
            for index in range.location..<NSMaxRange(range) {
                literal[index - start] = value
            }
        }
        func add(_ trait: InlineTraits, to range: NSRange) {
            for index in range.location..<NSMaxRange(range) {
                traits[index - start].insert(trait)
            }
        }
        func isLiteral(_ range: NSRange) -> Bool {
            (range.location..<NSMaxRange(range)).contains { literal[$0 - start] }
        }

        // Escapes and code spans, scanned together so a backslash inside code
        // stays literal and an escaped backtick does not open code.
        var index = start
        while index < end {
            let value = character(at: index)
            if value == Self.backslash,
               index + 1 < end,
               Self.isEscapable(character(at: index + 1)) {
                hidden.append((NSRange(location: index, length: 1), .other))
                mark(NSRange(location: index, length: 2))
                index += 2
                continue
            }
            if value == Self.backtick {
                let count = runLength(of: Self.backtick, from: index, end: end)
                guard let closing = closingBacktickRun(
                    length: count,
                    from: index + count,
                    end: end
                ) else {
                    mark(NSRange(location: index, length: count))
                    index += count
                    continue
                }
                let codeRange = NSRange(location: index, length: closing + count - index)
                mark(codeRange)
                add(.code, to: NSRange(location: index + count, length: closing - index - count))
                hidden.append((NSRange(location: index, length: count), .other))
                hidden.append((NSRange(location: closing, length: count), .other))
                index = NSMaxRange(codeRange)
                continue
            }
            index += 1
        }

        for match in Self.link.matches(in: source, range: range) {
            let label = match.range(at: 1)
            let destination = match.range(at: 2)
            let tail = NSRange(
                location: NSMaxRange(label),
                length: NSMaxRange(match.range) - NSMaxRange(label)
            )
            let opening = NSRange(location: match.range.location, length: 1)
            guard !isLiteral(opening), !isLiteral(tail),
                  let url = URL(string: string.substring(with: destination)) else {
                continue
            }
            mark(opening)
            mark(tail)
            add(.link, to: label)
            for position in label.location..<NSMaxRange(label) {
                containers[position - start] = links.count + 1
            }
            links.append((label, url))
            hidden.append((opening, .other))
            hidden.append((tail, .other))
        }

        for match in Self.bareURL.matches(in: source, range: range) {
            let urlRange = trimmedURLRange(match.range)
            guard urlRange.length > 0,
                  !isLiteral(urlRange),
                  !traits[(urlRange.location - start)..<(NSMaxRange(urlRange) - start)]
                    .contains(where: { $0.contains(.link) }),
                  let url = URL(string: string.substring(with: urlRange)) else {
                continue
            }
            mark(urlRange)
            add(.link, to: urlRange)
            links.append((urlRange, url))
        }

        for match in Self.underlineTag.matches(in: source, range: range) {
            let opening = NSRange(location: match.range.location, length: 3)
            let closing = NSRange(location: NSMaxRange(match.range) - 4, length: 4)
            guard !isLiteral(opening), !isLiteral(closing) else { continue }
            mark(opening)
            mark(closing)
            add(.underline, to: match.range(at: 1))
            hidden.append((opening, .style))
            hidden.append((closing, .style))
        }

        var delimiters: [DelimiterRun] = []
        index = start
        while index < end {
            let value = character(at: index)
            guard value == Self.asterisk || value == Self.underscore || value == Self.tilde,
                  !literal[index - start] else {
                index += 1
                continue
            }
            var runEnd = index + 1
            while runEnd < end, character(at: runEnd) == value, !literal[runEnd - start] {
                runEnd += 1
            }
            let count = runEnd - index
            defer { index = runEnd }
            if value == Self.tilde, count != 2 { continue }

            let before = index > start ? character(at: index - 1) : Self.space
            let after = runEnd < end ? character(at: runEnd) : Self.space
            let leftFlanking = !Self.isWhitespace(after)
                && (!Self.isPunctuation(after)
                    || Self.isWhitespace(before)
                    || Self.isPunctuation(before))
            let rightFlanking = !Self.isWhitespace(before)
                && (!Self.isPunctuation(before)
                    || Self.isWhitespace(after)
                    || Self.isPunctuation(after))
            let canOpen: Bool
            let canClose: Bool
            if value == Self.underscore {
                canOpen = leftFlanking && (!rightFlanking || Self.isPunctuation(before))
                canClose = rightFlanking && (!leftFlanking || Self.isPunctuation(after))
            } else {
                // CommonMark also looks at punctuation here, which would show the markers
                // of `**Note:**text`.
                canOpen = !Self.isWhitespace(after)
                canClose = !Self.isWhitespace(before)
            }
            guard canOpen || canClose else { continue }
            delimiters.append(DelimiterRun(
                character: value,
                start: index,
                count: count,
                originalCount: count,
                canOpen: canOpen,
                canClose: canClose,
                container: containers[index - start]
            ))
        }

        var closerIndex = 0
        while closerIndex < delimiters.count {
            let closer = delimiters[closerIndex]
            guard closer.canClose, closer.count > 0,
                  let openerIndex = openerIndex(for: closerIndex, in: delimiters) else {
                closerIndex += 1
                continue
            }
            let opener = delimiters[openerIndex]
            let used = closer.character == Self.tilde || (opener.count >= 2 && closer.count >= 2)
                ? 2
                : 1
            let openingMarker = NSRange(
                location: opener.start + opener.count - used,
                length: used
            )
            let closingMarker = NSRange(location: closer.start, length: used)
            let trait: InlineTraits = closer.character == Self.tilde
                ? .strikethrough
                : used == 2 ? .bold : .italic
            add(trait, to: NSRange(
                location: NSMaxRange(openingMarker),
                length: closingMarker.location - NSMaxRange(openingMarker)
            ))
            hidden.append((openingMarker, .style))
            hidden.append((closingMarker, .style))
            delimiters[openerIndex].count -= used
            delimiters[closerIndex].count -= used
            delimiters[closerIndex].start += used
            for between in (openerIndex + 1)..<closerIndex {
                delimiters[between].count = 0
            }
        }

        var runStart = 0
        while runStart < traits.count {
            var runEnd = runStart + 1
            while runEnd < traits.count, traits[runEnd] == traits[runStart] {
                runEnd += 1
            }
            if !traits[runStart].isEmpty {
                apply(
                    traits[runStart],
                    to: NSRange(location: start + runStart, length: runEnd - runStart),
                    lineFont: lineFont
                )
            }
            runStart = runEnd
        }
        for link in links {
            text.addAttribute(.link, value: link.url, range: link.range)
        }
    }

    private func openerIndex(for closerIndex: Int, in delimiters: [DelimiterRun]) -> Int? {
        let closer = delimiters[closerIndex]
        var index = closerIndex - 1
        while index >= 0 {
            let opener = delimiters[index]
            if opener.count > 0,
               opener.canOpen,
               opener.character == closer.character,
               opener.container == closer.container {
                if closer.character == Self.tilde {
                    if opener.count == 2, closer.count == 2 { return index }
                } else if !((opener.canClose || closer.canOpen)
                    && (opener.originalCount + closer.originalCount) % 3 == 0
                    && !(opener.originalCount % 3 == 0 && closer.originalCount % 3 == 0)) {
                    return index
                }
            }
            index -= 1
        }
        return nil
    }

    private func apply(_ traits: InlineTraits, to range: NSRange, lineFont: NSFont) {
        var attributes: [NSAttributedString.Key: Any] = [
            MarkdownStyling.inlineStylesAttribute: traits.rawValue,
        ]
        if traits.contains(.code) {
            attributes[.font] = codeFont(for: lineFont, bold: traits.contains(.bold))
            attributes[MarkdownStyling.inlineCodeAttribute] = true
        } else if traits.contains(.bold) || traits.contains(.italic) {
            attributes[.font] = font(
                lineFont,
                bold: traits.contains(.bold),
                italic: traits.contains(.italic)
            )
        }
        if traits.contains(.link) {
            attributes[.foregroundColor] = NSColor.linkColor
        } else if traits.contains(.code) {
            attributes[.foregroundColor] = NSColor.labelColor
        } else if traits.contains(.bold) {
            attributes[.foregroundColor] = tintColor
        }
        if traits.contains(.link) || traits.contains(.underline) {
            attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        if traits.contains(.strikethrough) {
            attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }
        text.addAttributes(attributes, range: range)
    }

    // MARK: - Helpers

    private func character(at index: Int) -> unichar {
        string.character(at: index)
    }

    private func runLength(of value: unichar, from index: Int, end: Int) -> Int {
        var position = index
        while position < end, character(at: position) == value {
            position += 1
        }
        return position - index
    }

    private func closingBacktickRun(length: Int, from index: Int, end: Int) -> Int? {
        var position = index
        while position < end {
            guard character(at: position) == Self.backtick else {
                position += 1
                continue
            }
            let count = runLength(of: Self.backtick, from: position, end: end)
            if count == length { return position }
            position += count
        }
        return nil
    }

    /// Drops sentence punctuation and unbalanced closing parentheses that
    /// follow a bare URL in prose.
    private func trimmedURLRange(_ range: NSRange) -> NSRange {
        var length = range.length
        let trailing: Set<unichar> = Set(".,:;!?'\"*_~".utf16)
        while length > 0 {
            let last = character(at: range.location + length - 1)
            if trailing.contains(last) {
                length -= 1
                continue
            }
            if last == 0x29 {
                let candidate = string.substring(with: NSRange(location: range.location, length: length))
                let opening = candidate.utf16.filter { $0 == 0x28 }.count
                let closing = candidate.utf16.filter { $0 == 0x29 }.count
                if closing > opening {
                    length -= 1
                    continue
                }
            }
            break
        }
        return NSRange(location: range.location, length: length)
    }

    private func font(_ base: NSFont, bold: Bool, italic: Bool, size: CGFloat? = nil) -> NSFont {
        let pointSize = size ?? base.pointSize
        let key = "\(base.fontName)|\(pointSize)|\(bold)|\(italic)"
        if let cached = fonts[key] { return cached }
        let manager = NSFontManager.shared
        var converted = NSFont(descriptor: base.fontDescriptor, size: pointSize) ?? base
        if bold {
            let candidate = manager.convert(converted, toHaveTrait: .boldFontMask)
            converted = manager.traits(of: candidate).contains(.boldFontMask)
                ? candidate
                : .boldSystemFont(ofSize: pointSize)
        }
        if italic {
            let candidate = manager.convert(converted, toHaveTrait: .italicFontMask)
            converted = manager.traits(of: candidate).contains(.italicFontMask)
                ? candidate
                : slanted(converted)
        }
        fonts[key] = converted
        return converted
    }

    /// An italic for fonts that have none, such as American Typewriter.
    private func slanted(_ font: NSFont) -> NSFont {
        let size = font.pointSize
        let transform = AffineTransform(
            m11: size, m12: 0, m21: size * 0.21, m22: size, tX: 0, tY: 0
        )
        return NSFont(descriptor: font.fontDescriptor, textTransform: transform) ?? font
    }

    private func codeFont(for lineFont: NSFont, bold: Bool) -> NSFont {
        NSFont.monospacedSystemFont(
            ofSize: max(11, lineFont.pointSize * 0.94),
            weight: bold ? .semibold : .regular
        )
    }

    private static func isSpaceOrTab(_ value: unichar) -> Bool {
        value == space || value == tab
    }

    static func isWhitespace(_ value: unichar) -> Bool {
        switch value {
        case 0x09, 0x0A, 0x0C, 0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A,
             0x2028, 0x2029, 0x202F, 0x205F, 0x3000, objectReplacement:
            true
        default:
            false
        }
    }

    private static func isPunctuation(_ value: unichar) -> Bool {
        if value < 0x80 {
            return (0x21...0x2F).contains(value)
                || (0x3A...0x40).contains(value)
                || (0x5B...0x60).contains(value)
                || (0x7B...0x7E).contains(value)
        }
        guard let scalar = Unicode.Scalar(value) else { return false }
        return symbolCharacters.contains(scalar)
    }

    private static func isEscapable(_ value: unichar) -> Bool {
        // \ * _ ~ ` # [ ] < >
        [0x5C, 0x2A, 0x5F, 0x7E, 0x60, 0x23, 0x5B, 0x5D, 0x3C, 0x3E].contains(value)
    }
}
