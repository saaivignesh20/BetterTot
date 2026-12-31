import AppKit

/// One character of a line, with the styles it shows and the role it has when it is
/// hidden Markdown syntax.
struct StyledCharacter {
    let value: unichar
    let location: Int
    var traits: InlineTraits
    let syntax: HiddenSyntaxKind?

    var isWhitespace: Bool { MarkdownRenderer.isWhitespace(value) }

    static func characters(of text: NSAttributedString, in range: NSRange) -> [StyledCharacter] {
        let string = text.string as NSString
        var characters: [StyledCharacter] = []
        characters.reserveCapacity(range.length)
        text.enumerateAttributes(in: range) { attributes, range, _ in
            let traits = attributes[MarkdownStyling.inlineStylesAttribute] as? UInt8 ?? 0
            let syntax = attributes[MarkdownStyling.hiddenSyntaxKindAttribute] as? Int
            for location in range.location..<NSMaxRange(range) {
                characters.append(StyledCharacter(
                    value: string.character(at: location),
                    location: location,
                    traits: InlineTraits(rawValue: traits),
                    syntax: syntax.flatMap(HiddenSyntaxKind.init)
                ))
            }
        }
        return characters
    }
}

/// Markdown source for a line, written again from its characters and their styles.
struct StyledLine {
    private(set) var source = ""
    /// Where each character starts and ends in `source`, and where the closing markers
    /// behind it end.
    private(set) var starts: [Int] = []
    private(set) var ends: [Int] = []
    private(set) var closingEnds: [Int] = []

    /// Markdown cannot write every mix of overlapping styles. This gives up a style
    /// before it shows a marker. `characters` must not contain style markers.
    static func writing(_ characters: [StyledCharacter]) -> StyledLine {
        for dropped in [[], .italic, .bold, [.bold, .italic]] as [InlineTraits] {
            let kept = characters.map { character in
                var character = character
                character.traits.subtract(dropped)
                return character
            }
            let line = StyledLine(kept)
            if line.shows(kept) { return line }
        }
        return StyledLine(characters.map { character in
            var character = character
            character.traits = []
            return character
        })
    }

    private init(_ characters: [StyledCharacter]) {
        let traits = Self.traitsWithoutOuterSpaces(characters)
        var open: [MarkdownInlineStyle] = []
        var length = 0
        var values: [unichar] = []

        func append(_ marker: String) {
            values.append(contentsOf: marker.utf16)
            length += marker.utf16.count
        }
        func close(to wanted: InlineTraits) {
            guard let first = open.firstIndex(where: { !wanted.contains($0.trait) }) else { return }
            for style in open[first...].reversed() { append(style.markers.closing) }
            open.removeSubrange(first...)
        }

        for index in characters.indices {
            // Styles that reach further open first, so the markers nest.
            let opening = MarkdownInlineStyle.allCases
                .filter { traits[index].contains($0.trait) && !open.contains($0) }
                .map { style in
                    (style, traits[index...].firstIndex { !$0.contains(style.trait) } ?? traits.count)
                }
                .enumerated()
                .sorted { ($1.element.1, $0.offset) < ($0.element.1, $1.offset) }
                .map(\.element.0)
            for style in opening {
                append(style.markers.opening)
                open.append(style)
            }
            starts.append(length)
            values.append(characters[index].value)
            length += 1
            ends.append(length)
            close(to: index + 1 < traits.count ? traits[index + 1] : [])
            closingEnds.append(length)
        }
        source = String(utf16CodeUnits: values, count: values.count)
    }

    /// Markers do not work next to a space inside them, so a space only keeps the
    /// styles that both its neighbours have.
    private static func traitsWithoutOuterSpaces(
        _ characters: [StyledCharacter]
    ) -> [InlineTraits] {
        var traits = characters.map { $0.traits.intersection(.emphasis) }
        var index = 0
        while index < characters.count {
            guard characters[index].isWhitespace else {
                index += 1
                continue
            }
            let start = index
            while index < characters.count, characters[index].isWhitespace { index += 1 }
            let both = start > 0 && index < characters.count
                ? traits[start - 1].intersection(traits[index])
                : []
            for space in start..<index { traits[space].formIntersection(both) }
        }
        return traits
    }

    /// Whether the editor shows exactly `characters` for this source.
    private func shows(_ characters: [StyledCharacter]) -> Bool {
        let text = NSMutableAttributedString(string: source)
        MarkdownStyling.apply(to: text, baseFont: .systemFont(ofSize: 14), tintColor: .labelColor)
        let shown = StyledCharacter
            .characters(of: text, in: NSRange(location: 0, length: text.length))
            .filter { $0.syntax != .style }
        return shown.count == characters.count && zip(shown, characters).allSatisfy {
            // The `# ` of a title hides once the title has text.
            $0.value == $1.value
                && ($0.syntax == .heading || $1.syntax == .heading
                    || ($0.syntax == nil) == ($1.syntax == nil))
                && ($1.isWhitespace || $1.syntax != nil
                    || $0.traits.intersection(.emphasis) == $1.traits.intersection(.emphasis))
        }
    }
}
