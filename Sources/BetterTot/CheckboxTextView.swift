import AppKit

enum AutomaticListKind {
    case bulleted
    case dash
    case numbered
    case checkbox
}

struct AutomaticListLine {
    let indentationLength: Int
    let markerLength: Int
    let clickableMarkerLength: Int
    let continuationMarker: String
    let normalizedMarker: String?
    let toggledMarker: String?
    let isEmpty: Bool
    let kind: AutomaticListKind

    var isCheckbox: Bool { toggledMarker != nil }
    var isChecked: Bool { normalizedMarker == "☑ " }

    static func parse(_ line: NSString) -> AutomaticListLine? {
        var indentationLength = 0
        while indentationLength < line.length {
            let character = line.character(at: indentationLength)
            guard character == 0x20 || character == 0x09 else { break }
            indentationLength += 1
        }

        let remainder = line.substring(from: indentationLength)
        let checkboxMarkers: [(String, String, String, String, Int)] = [
            ("☐ ", "☐ ", "☐ ", "☑ ", 1),
            ("☑ ", "☐ ", "☑ ", "☐ ", 1),
            ("- [ ] ", "☐ ", "☐ ", "☑ ", 6),
            ("- [x] ", "☐ ", "☑ ", "☐ ", 6),
            ("- [X] ", "☐ ", "☑ ", "☐ ", 6),
            ("⬜ ", "☐ ", "☐ ", "☑ ", 2),
            ("✅ ", "☐ ", "☑ ", "☐ ", 2),
        ]
        if let marker = checkboxMarkers.first(where: { remainder.hasPrefix($0.0) }) {
            let markerLength = (marker.0 as NSString).length
            let contentStart = indentationLength + markerLength
            let content = line.substring(from: contentStart)
            return AutomaticListLine(
                indentationLength: indentationLength,
                markerLength: markerLength,
                clickableMarkerLength: marker.4,
                continuationMarker: marker.1,
                normalizedMarker: marker.2,
                toggledMarker: marker.3,
                isEmpty: content.trimmingCharacters(in: .whitespaces).isEmpty,
                kind: .checkbox
            )
        }

        if remainder.hasPrefix("- ") {
            let content = line.substring(from: indentationLength + 2)
            return AutomaticListLine(
                indentationLength: indentationLength,
                markerLength: 2,
                clickableMarkerLength: 0,
                continuationMarker: "- ",
                normalizedMarker: nil,
                toggledMarker: nil,
                isEmpty: content.trimmingCharacters(in: .whitespaces).isEmpty,
                kind: .dash
            )
        }

        for marker in ["* ", "• "] where remainder.hasPrefix(marker) {
            let markerLength = (marker as NSString).length
            let content = line.substring(from: indentationLength + markerLength)
            return AutomaticListLine(
                indentationLength: indentationLength,
                markerLength: markerLength,
                clickableMarkerLength: 0,
                continuationMarker: "• ",
                normalizedMarker: nil,
                toggledMarker: nil,
                isEmpty: content.trimmingCharacters(in: .whitespaces).isEmpty,
                kind: .bulleted
            )
        }

        let remainderString = remainder as NSString
        var digitLength = 0
        while digitLength < remainderString.length {
            let character = remainderString.character(at: digitLength)
            guard (0x30...0x39).contains(character) else { break }
            digitLength += 1
        }
        guard digitLength > 0,
              digitLength + 1 < remainderString.length,
              remainderString.character(at: digitLength) == 0x2E,
              remainderString.character(at: digitLength + 1) == 0x20,
              let number = Int(remainderString.substring(to: digitLength)) else {
            return nil
        }

        let markerLength = digitLength + 2
        let content = line.substring(from: indentationLength + markerLength)
        return AutomaticListLine(
            indentationLength: indentationLength,
            markerLength: markerLength,
            clickableMarkerLength: 0,
            continuationMarker: "\(number + 1). ",
            normalizedMarker: nil,
            toggledMarker: nil,
            isEmpty: content.trimmingCharacters(in: .whitespaces).isEmpty,
            kind: .numbered
        )
    }
}

private struct CheckboxOffsetReplacement {
    let sourceRange: NSRange
    let displayRange: NSRange
}

struct CheckboxCoordinateMap {
    fileprivate let replacements: [CheckboxOffsetReplacement]

    func displayRange(forSourceRange sourceRange: NSRange) -> NSRange {
        let start = displayOffset(forSourceOffset: sourceRange.location)
        let end = displayOffset(forSourceOffset: NSMaxRange(sourceRange))
        return NSRange(location: start, length: max(0, end - start))
    }

    func sourceRange(forDisplayRange displayRange: NSRange) -> NSRange {
        let start = sourceOffset(forDisplayOffset: displayRange.location)
        let end = sourceOffset(forDisplayOffset: NSMaxRange(displayRange))
        return NSRange(location: start, length: max(0, end - start))
    }

    private func displayOffset(forSourceOffset offset: Int) -> Int {
        var delta = 0
        for replacement in replacements {
            let source = replacement.sourceRange
            let display = replacement.displayRange
            if offset < source.location { break }
            if offset <= NSMaxRange(source) {
                let relative = offset - source.location
                if relative == 0 { return display.location }
                if relative >= source.length { return NSMaxRange(display) }
                return display.location + min(1, display.length)
            }
            delta += display.length - source.length
        }
        return max(0, offset + delta)
    }

    private func sourceOffset(forDisplayOffset offset: Int) -> Int {
        var delta = 0
        for replacement in replacements {
            let source = replacement.sourceRange
            let display = replacement.displayRange
            if offset < display.location { break }
            if offset <= NSMaxRange(display) {
                let relative = offset - display.location
                if relative == 0 { return source.location }
                if relative >= display.length { return NSMaxRange(source) }
                return source.location + max(1, source.length - 1)
            }
            delta += source.length - display.length
        }
        return max(0, offset + delta)
    }
}

struct CheckboxTextProjection {
    let attributedString: NSAttributedString
    let canonicalSource: String
    let inputToDisplayMap: CheckboxCoordinateMap
    let codeBlocks: [NSRange]
}

struct CanonicalCheckboxText {
    let source: String
    let sourceRange: NSRange
}

final class CheckboxAttachmentCell: NSTextAttachmentCell {
    let isChecked: Bool
    var baseFont: NSFont
    var tintColor: NSColor {
        didSet { updateImage() }
    }

    init(isChecked: Bool, tintColor: NSColor, baseFont: NSFont) {
        self.isChecked = isChecked
        self.tintColor = tintColor
        self.baseFont = baseFont
        super.init(textCell: "")
        updateImage()
        setAccessibilityRole(.checkBox)
        setAccessibilityLabel(isChecked ? "Completed checkbox" : "Unchecked checkbox")
        setAccessibilityValue(isChecked)
    }

    required init(coder: NSCoder) {
        isChecked = false
        tintColor = .controlAccentColor
        baseFont = .systemFont(ofSize: 14)
        super.init(coder: coder)
        updateImage()
    }

    override var cellSize: NSSize {
        NSSize(width: boxSize + 4, height: boxSize + 4)
    }

    override func cellBaselineOffset() -> NSPoint {
        NSPoint(x: 0, y: -round(boxSize * 0.20) - 1)
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?) {
        let boxRect = NSRect(
            x: cellFrame.minX,
            y: cellFrame.midY - boxSize / 2 + 1,
            width: boxSize,
            height: boxSize
        )
        if isChecked {
            tintColor.setFill()
            NSBezierPath(roundedRect: boxRect, xRadius: 3, yRadius: 3).fill()
            checkmarkImage?.draw(in: boxRect.insetBy(dx: 3, dy: 3))
        } else {
            let lineWidth: CGFloat = 2
            let strokeRect = boxRect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
            let box = NSBezierPath(roundedRect: strokeRect, xRadius: 2, yRadius: 2)
            tintColor.setStroke()
            box.lineWidth = lineWidth
            box.stroke()
        }
    }

    private func updateImage() {
        image = nil
    }

    private var checkmarkImage: NSImage? {
        let configuration = NSImage.SymbolConfiguration(
            pointSize: boxSize * 0.66,
            weight: .bold
        )
            .applying(NSImage.SymbolConfiguration(paletteColors: [checkmarkColor]))
        return NSImage(
            systemSymbolName: "checkmark",
            accessibilityDescription: "Completed"
        )?.withSymbolConfiguration(configuration)
    }

    private var checkmarkColor: NSColor {
        guard let color = tintColor.usingColorSpace(.deviceRGB) else {
            return .black
        }
        let luminance = 0.2126 * color.redComponent
            + 0.7152 * color.greenComponent
            + 0.0722 * color.blueComponent
        return luminance > 0.55 ? .black : .white
    }

    private var boxSize: CGFloat {
        min(32, max(14, round(baseFont.pointSize * 1.1)))
    }
}

private struct SerializedCheckboxText {
    let source: String
    let plainText: String
    let map: CheckboxCoordinateMap
}

final class CheckboxTextView: NSTextView, NSTextStorageDelegate {
    var onCheckboxActivation: ((Int) -> Void)?
    private var codeBlocks: [NSRange] = []
    /// Character edits since the text was last styled.
    private var unstyledEdit: TextEdit?
    private var checkboxTintColor = NSColor.controlAccentColor
    private var editorBaseFont = NSFont.systemFont(ofSize: 14)
    private var isTrackingCheckboxGesture = false
    /// Styles toggled at a caret with nothing selected; the next typed text is
    /// wrapped in their markers. Only valid while the caret stays at
    /// `pendingInlineStyleLocation`.
    private var pendingInlineStyles: [MarkdownInlineStyle] = []
    private var pendingInlineStyleLocation = NSNotFound
    /// Closing markers followed by spaces typed inside the styled text. The next word
    /// moves the markers behind it. Only valid while the caret stays at `caret`.
    private var spaceAfterStyle: (closing: NSRange, caret: Int)?
    private var isTyping = false
    /// The new text of the edit in progress, or nil when the app wrote its markers.
    private var lastChange: (range: NSRange, replacesText: Bool)?
    /// Where a repair put the caret. AppKit can still move it after `didChangeText`.
    private var repairedCaret: Int?

    static func makeScrollable() -> (scrollView: NSScrollView, textView: CheckboxTextView) {
        let textView = CheckboxTextView(frame: .zero)
        // Reading layoutManager selects TextKit 1, which the custom drawing needs.
        if textView.layoutManager != nil {
            textView.textContainer?.replaceLayoutManager(MarkdownLayoutManager())
        }
        textView.textStorage?.delegate = textView
        textView.minSize = .zero
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(
            width: 0,
            height: CGFloat.greatestFiniteMagnitude
        )

        let scrollView = SlimScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.documentView = textView
        return (scrollView, textView)
    }

    var sourceText: String {
        serializeCurrentText().source
    }

    var plainText: String {
        serializeCurrentText().plainText
    }

    func sourceRange(forDisplayRange range: NSRange) -> NSRange {
        serializeCurrentText().map.sourceRange(forDisplayRange: range)
    }

    func displayRange(forSourceRange range: NSRange) -> NSRange {
        serializeCurrentText().map.displayRange(forSourceRange: range)
    }

    func selectionRangeBySkippingHiddenSyntax(
        _ proposed: NSRange,
        from previous: NSRange
    ) -> NSRange {
        // Typing also moves the caret, but it must stay inside the styled text.
        guard !isTyping, !hasMarkedText(),
              proposed.length == 0,
              previous.length == 0,
              proposed.location != previous.location,
              proposed.location < attributedString().length,
              let hiddenRange = hiddenSyntaxRange(at: proposed.location) else {
            return proposed
        }
        return NSRange(
            location: proposed.location > previous.location
                ? NSMaxRange(hiddenRange)
                : hiddenRange.location,
            length: 0
        )
    }

    func sourceSafeRange(forVisibleSelection selection: NSRange) -> NSRange {
        guard selection.location != NSNotFound, selection.length > 0 else { return selection }
        let lowerBound = selection.location
        let upperBound = NSMaxRange(selection)
        let leading = lowerBound > 0 ? hiddenSyntaxRange(at: lowerBound - 1) : nil
        let trailing = upperBound < attributedString().length
            ? hiddenSyntaxRange(at: upperBound)
            : nil

        if let leading,
           NSMaxRange(leading) == lowerBound,
           let trailing,
           trailing.location == upperBound {
            return NSRange(
                location: leading.location,
                length: NSMaxRange(trailing) - leading.location
            )
        }

        let string = attributedString().string as NSString
        let lineRange = string.lineRange(for: selection)
        var lineContentEnd = NSMaxRange(lineRange)
        while lineContentEnd > lineRange.location,
              [0x0A, 0x0D].contains(string.character(at: lineContentEnd - 1)) {
            lineContentEnd -= 1
        }
        if let leading,
           leading.location == lineRange.location,
           NSMaxRange(leading) == lowerBound,
           upperBound == lineContentEnd {
            return NSRange(
                location: leading.location,
                length: upperBound - leading.location
            )
        }
        return selection
    }

    @discardableResult
    func setSourceText(
        _ source: String,
        baseFont: NSFont,
        tintColor: NSColor
    ) -> CheckboxTextProjection {
        checkboxTintColor = tintColor
        editorBaseFont = baseFont
        let projection = Self.project(source, baseFont: baseFont, tintColor: tintColor)
        textStorage?.setAttributedString(projection.attributedString)
        codeBlocks = projection.codeBlocks
        unstyledEdit = nil
        typingAttributes[.font] = baseFont
        typingAttributes[.foregroundColor] = NSColor.labelColor
        typingAttributes[.paragraphStyle] = Self.paragraphStyle(for: baseFont)
        pendingInlineStyles.removeAll()
        spaceAfterStyle = nil
        window?.invalidateCursorRects(for: self)
        return projection
    }

    func attributedPresentation(for source: String) -> NSAttributedString {
        Self.project(
            source,
            baseFont: editorBaseFont,
            tintColor: checkboxTintColor
        ).attributedString
    }

    func updateCheckboxPresentation(baseFont: NSFont, tintColor: NSColor) {
        checkboxTintColor = tintColor
        editorBaseFont = baseFont
        typingAttributes[.font] = baseFont
        typingAttributes[.foregroundColor] = NSColor.labelColor
        let paragraphStyle = Self.paragraphStyle(for: baseFont)
        typingAttributes[.paragraphStyle] = paragraphStyle
        let fullRange = NSRange(location: 0, length: attributedString().length)
        if fullRange.length > 0 {
            textStorage?.addAttributes(
                [
                    .font: baseFont,
                    .foregroundColor: NSColor.labelColor,
                    .paragraphStyle: paragraphStyle,
                ],
                range: fullRange
            )
        }
        textStorage?.enumerateAttribute(
            .attachment,
            in: fullRange
        ) { value, _, _ in
            guard let attachment = value as? NSTextAttachment,
                  let cell = attachment.attachmentCell as? CheckboxAttachmentCell else {
                return
            }
            cell.baseFont = baseFont
            cell.tintColor = tintColor
        }
        applyCheckboxHangingIndents(baseFont: baseFont)
        if let textStorage {
            codeBlocks = MarkdownStyling.apply(
                to: textStorage,
                baseFont: baseFont,
                tintColor: tintColor
            )
            unstyledEdit = nil
        }
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    static func canonicalize(_ source: String, sourceRange: NSRange) -> CanonicalCheckboxText {
        let sourceLength = (source as NSString).length
        let location = min(max(0, sourceRange.location), sourceLength)
        let clampedRange = NSRange(
            location: location,
            length: min(max(0, sourceRange.length), sourceLength - location)
        )
        let projection = project(
            source,
            baseFont: .systemFont(ofSize: 14),
            tintColor: .controlAccentColor
        )
        let displayRange = projection.inputToDisplayMap.displayRange(
            forSourceRange: clampedRange
        )
        let canonicalMap = serialize(projection.attributedString).map
        return CanonicalCheckboxText(
            source: projection.canonicalSource,
            sourceRange: canonicalMap.sourceRange(forDisplayRange: displayRange)
        )
    }

    func fitDocument(to scrollView: NSScrollView) {
        let contentSize = scrollView.contentSize
        frame = NSRect(origin: .zero, size: contentSize)
        minSize = NSSize(width: 0, height: contentSize.height)
        updateTextContainerWidth(for: contentSize.width)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateTextContainerWidth(for: newSize.width)
    }

    private func updateTextContainerWidth(for viewWidth: CGFloat) {
        textContainer?.containerSize = NSSize(
            width: max(0, viewWidth - (textContainerInset.width * 2)),
            height: CGFloat.greatestFiniteMagnitude
        )
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard let layoutManager, let textContainer else { return }
        // Cursor rects are clipped to the visible area, so skip the rest.
        let visibleGlyphs = layoutManager.glyphRange(
            forBoundingRect: visibleRect.offsetBy(
                dx: -textContainerOrigin.x,
                dy: -textContainerOrigin.y
            ),
            in: textContainer
        )
        let visibleRange = layoutManager.characterRange(
            forGlyphRange: visibleGlyphs,
            actualGlyphRange: nil
        )
        textStorage?.enumerateAttribute(.attachment, in: visibleRange) { value, range, _ in
            guard value is NSTextAttachment else { return }
            let glyphRange = layoutManager.glyphRange(
                forCharacterRange: range,
                actualCharacterRange: nil
            )
            let bounds = layoutManager.boundingRect(
                forGlyphRange: glyphRange,
                in: textContainer
            ).offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        if checkboxCharacterIndex(atWindowPoint: event.locationInWindow) != nil {
            NSCursor.pointingHand.set()
        } else {
            super.cursorUpdate(with: event)
        }
    }

    func textStorage(
        _ textStorage: NSTextStorage,
        didProcessEditing editedMask: NSTextStorageEditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        let edit = TextEdit(range: editedRange, lengthDelta: delta)
        unstyledEdit = unstyledEdit?.followed(by: edit) ?? edit
    }

    override func didChangeText() {
        let change = lastChange
        lastChange = nil
        pendingInlineStyles.removeAll()
        spaceAfterStyle = nil
        if let change, !hasMarkedText(),
           undoManager?.isUndoing != true, undoManager?.isRedoing != true {
            let lines = editedLines(change.range, replacesText: change.replacesText)
            restyleEditedText()
            if !lines.isEmpty { repairStyles(after: change.range, lines: lines) }
        } else {
            restyleEditedText()
        }
        super.didChangeText()
        window?.invalidateCursorRects(for: self)
    }

    private func restyleEditedText() {
        guard let textStorage, let edit = unstyledEdit else { return }
        unstyledEdit = nil
        codeBlocks = MarkdownStyling.update(
            textStorage,
            after: edit,
            previousCodeBlocks: codeBlocks,
            baseFont: editorBaseFont,
            tintColor: checkboxTintColor
        )
    }

    override func mouseDown(with event: NSEvent) {
        guard let characterIndex = checkboxCharacterIndex(
            atWindowPoint: event.locationInWindow
        ) else {
            isTrackingCheckboxGesture = false
            super.mouseDown(with: event)
            return
        }

        isTrackingCheckboxGesture = true
        if event.clickCount == 1 {
            onCheckboxActivation?(characterIndex)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isTrackingCheckboxGesture else { return }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        guard isTrackingCheckboxGesture else {
            super.mouseUp(with: event)
            return
        }
        isTrackingCheckboxGesture = false
    }

    override func copy(_ sender: Any?) {
        let selection = sourceSafeRange(forVisibleSelection: selectedRange())
        guard selection.location != NSNotFound, selection.length > 0 else { return }
        let selected = attributedString().attributedSubstring(from: selection)
        let serialized = Self.serialize(selected)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(serialized.source, forType: .string)
    }

    override func cut(_ sender: Any?) {
        let selection = sourceSafeRange(forVisibleSelection: selectedRange())
        guard selection.location != NSNotFound, selection.length > 0 else { return }
        setSelectedRange(selection)
        copy(sender)
        replaceCharacters(in: selection, withSourceText: "", repairsStyles: true)
    }

    override func paste(_ sender: Any?) {
        guard let pasted = NSPasteboard.general.string(forType: .string) else { return }
        replaceCharacters(in: selectedRange(), withSourceText: pasted, repairsStyles: true)
    }

    @discardableResult
    func toggleInlineStyle(_ style: MarkdownInlineStyle) -> Bool {
        var selection = selectedRange()
        guard !hasMarkedText(),
              selection.location != NSNotFound,
              NSMaxRange(selection) <= attributedString().length else {
            return false
        }

        if selection.length == 0 {
            if let space = spaceAfterStyle(endingAt: selection.location),
               style.markerPairs.contains(where: {
                   (attributedString().string as NSString)
                       .substring(with: space.closing).hasPrefix($0.closing)
               }) {
                // The caret is already behind the styled text.
                spaceAfterStyle = nil
                return true
            }
            if pendingInlineStyleLocation != selection.location {
                pendingInlineStyles.removeAll()
            }
            if let index = pendingInlineStyles.firstIndex(of: style) {
                pendingInlineStyles.remove(at: index)
            } else if let closing = closingSyntaxRange(for: style, at: selection.location) {
                // The caret sits at the end of styled text: step out of it.
                pendingInlineStyles.removeAll()
                setSelectedRange(NSRange(location: NSMaxRange(closing), length: 0))
                return true
            } else {
                pendingInlineStyles.append(style)
            }
            pendingInlineStyleLocation = selection.location
            return true
        }

        let string = attributedString().string as NSString
        while selection.length > 0,
              MarkdownRenderer.isWhitespace(string.character(at: NSMaxRange(selection) - 1)) {
            selection.length -= 1
        }
        while selection.length > 0,
              MarkdownRenderer.isWhitespace(string.character(at: selection.location)),
              string.character(at: selection.location) != 0xFFFC {
            selection.location += 1
            selection.length -= 1
        }
        guard selection.length > 0 else { return false }
        let line = lineContentRange(at: selection.location)
        guard NSMaxRange(selection) <= NSMaxRange(line),
              !attributedString().attributedSubstring(from: selection).containsCheckboxAttachment,
              !codeBlocks.contains(where: { NSIntersectionRange($0, line).length > 0 }) else {
            return false
        }

        // Rewrite the line, so styles that overlap the selection stay correct.
        let styled = sourceSafeRange(forVisibleSelection: selection)
        var characters = StyledCharacter.characters(of: attributedString(), in: line)
            .filter { $0.syntax != .style }
        let selected = characters.indices.filter {
            NSLocationInRange(characters[$0].location, styled) && characters[$0].syntax != .heading
        }
        guard let first = selected.first, let last = selected.last else { return false }
        let removes = selected.allSatisfy {
            characters[$0].isWhitespace || characters[$0].syntax != nil
                || characters[$0].traits.contains(style.trait)
        }
        for index in selected {
            if removes {
                characters[index].traits.remove(style.trait)
            } else {
                characters[index].traits.insert(style.trait)
            }
        }
        let rewritten = StyledLine.writing(characters)
        replaceLine(line, with: rewritten.source)
        didChangeText()
        select(NSRange(
            location: line.location + rewritten.starts[first],
            length: rewritten.ends[last] - rewritten.starts[first]
        ))
        return true
    }

    // MARK: - Hidden markers

    /// Remembers what an edit replaces, so `didChangeText` can repair the styles.
    override func shouldChangeText(
        in affectedCharRange: NSRange,
        replacementString: String?
    ) -> Bool {
        guard super.shouldChangeText(
            in: affectedCharRange,
            replacementString: replacementString
        ) else { return false }
        lastChange = replacementString.map {
            (
                NSRange(location: affectedCharRange.location, length: ($0 as NSString).length),
                affectedCharRange.length > 0
            )
        }
        return true
    }

    /// Edits only see the plain text, so they can remove one marker of a pair, or leave
    /// a pair around nothing. The other marker would then show up as `**`. This writes
    /// the markers of the edited lines again when that happened.
    private func repairStyles(after change: NSRange, lines: [[StyledCharacter]]) {
        var caret = NSMaxRange(change)
        var space: (closing: NSRange, caret: Int)?
        var isRepaired = false
        for line in lines.reversed() {
            guard let start = line.first?.location else { continue }
            let range = NSRange(location: start, length: line.count)
            guard !codeBlocks.contains(where: { NSIntersectionRange($0, range).length > 0 }) else {
                continue
            }
            let now = StyledCharacter.characters(of: attributedString(), in: range)
            func isExposed(_ index: Int) -> Bool {
                switch line[index].syntax {
                case nil: false
                case .heading: now[index].syntax == nil && index > 0 && line[0].syntax != .heading
                default: now[index].syntax == nil
                }
            }
            guard line.indices.contains(where: isExposed) else { continue }
            let kept = line.indices
                .filter { line[$0].syntax != .style && !isExposed($0) }
                .map { line[$0] }
            let rewritten = StyledLine.writing(kept)
            replaceLine(range, with: rewritten.source)
            isRepaired = true

            let lengthDelta = (rewritten.source as NSString).length - range.length
            if caret > NSMaxRange(range) {
                caret += lengthDelta
                continue
            }
            guard caret >= start else { continue }
            guard let previous = kept.lastIndex(where: { $0.location < caret }) else {
                caret = start
                continue
            }
            let isOutside = line[caret - 1 - start].syntax == .style
            caret = start + (isOutside ? rewritten.closingEnds : rewritten.ends)[previous]
            if kept[previous].isWhitespace,
               let word = kept[...previous].lastIndex(where: { !$0.isWhitespace }),
               !kept[previous].traits.intersection(kept[word].traits)
                .intersection(.emphasis).isEmpty,
               rewritten.closingEnds[word] > rewritten.ends[word] {
                space = (
                    NSRange(
                        location: start + rewritten.ends[word],
                        length: rewritten.closingEnds[word] - rewritten.ends[word]
                    ),
                    caret
                )
            }
        }
        guard isRepaired else { return }
        select(NSRange(location: caret, length: 0))
        repairedCaret = caret
        spaceAfterStyle = space
    }

    /// The edited lines before they are styled again. New text takes the style around it.
    private func editedLines(_ change: NSRange, replacesText: Bool) -> [[StyledCharacter]] {
        let text = attributedString()
        let string = text.string as NSString
        guard NSMaxRange(change) <= string.length else { return [] }
        let inserted = string.substring(with: change)
        // Someone who types a marker by hand is not done yet.
        if !replacesText, inserted.count == 1, "*_~`".contains(inserted) { return [] }
        let isPlain = !inserted.contains(where: \.isNewline)

        var lines: [[StyledCharacter]] = []
        var location = change.location
        while true {
            let range = lineContentRange(at: location)
            var line = StyledCharacter.characters(of: text, in: range)
            let first = max(0, change.location - range.location)
            let last = min(line.count, NSMaxRange(change) - range.location)
            if first < last {
                let left = first > 0 ? line[first - 1] : nil
                let right = last < line.count ? line[last] : nil
                let neighbour = left?.syntax == .style ? right : left
                let traits = isPlain && neighbour?.syntax != .style ? neighbour?.traits ?? [] : []
                for index in first..<last {
                    line[index] = StyledCharacter(
                        value: line[index].value,
                        location: line[index].location,
                        traits: traits,
                        syntax: nil
                    )
                }
            }
            if line.contains(where: { $0.syntax != nil }) { lines.append(line) }
            let next = NSMaxRange(string.lineRange(for: range))
            guard next > NSMaxRange(range), next <= NSMaxRange(change) else { return lines }
            location = next
        }
    }

    private func lineContentRange(at location: Int) -> NSRange {
        var start = 0
        var contentsEnd = 0
        (attributedString().string as NSString).getLineStart(
            &start,
            end: nil,
            contentsEnd: &contentsEnd,
            for: NSRange(location: location, length: 0)
        )
        return NSRange(location: start, length: contentsEnd - start)
    }

    /// Replaces only the part of the line that differs, which keeps its checkbox.
    private func replaceLine(_ range: NSRange, with source: String) {
        guard let textStorage else { return }
        let old = Array(textStorage.mutableString.substring(with: range).utf16)
        let new = Array(source.utf16)
        var prefix = 0
        while prefix < min(old.count, new.count), old[prefix] == new[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < min(old.count, new.count) - prefix,
              old[old.count - 1 - suffix] == new[new.count - 1 - suffix] { suffix += 1 }
        let changed = NSRange(
            location: range.location + prefix,
            length: old.count - prefix - suffix
        )
        let replacement = String(
            utf16CodeUnits: Array(new[prefix..<(new.count - suffix)]),
            count: new.count - prefix - suffix
        )
        guard shouldChangeText(in: changed, replacementString: replacement) else { return }
        lastChange = nil
        textStorage.replaceCharacters(in: changed, with: replacement)
        restyleEditedText()
    }

    /// Selects a place next to hidden markers without skipping them.
    private func select(_ range: NSRange) {
        let wasTyping = isTyping
        isTyping = true
        setSelectedRange(range)
        isTyping = wasTyping
    }

    private func spaceAfterStyle(endingAt caret: Int) -> (closing: NSRange, caret: Int)? {
        guard let space = spaceAfterStyle, space.caret == caret,
              caret <= attributedString().length else { return nil }
        let start = NSMaxRange(space.closing)
        guard start < caret, StyledCharacter.characters(
            of: attributedString(),
            in: NSRange(location: start, length: caret - start)
        ).allSatisfy({ $0.isWhitespace && $0.syntax == nil }) else { return nil }
        return space
    }

    /// Runs an AppKit edit and keeps the caret where a repair put it. Returns whether
    /// there was a repair.
    @discardableResult
    private func keepingRepairedCaret(_ edit: () -> Void) -> Bool {
        repairedCaret = nil
        edit()
        guard let caret = repairedCaret else { return false }
        repairedCaret = nil
        select(NSRange(location: caret, length: 0))
        return true
    }

    override func doCommand(by selector: Selector) {
        keepingRepairedCaret { super.doCommand(by: selector) }
    }

    override func deleteBackward(_ sender: Any?) {
        let start = selectedRange()
        let space = spaceAfterStyle(endingAt: start.location)
        guard start.length == 0, !hasMarkedText() else { 
            keepingRepairedCaret { super.deleteBackward(sender) }
            return
        }
        spaceAfterStyle = nil
        if let space {
            // The person is still typing styled text, so step back into it.
            guard !keepingRepairedCaret({ super.deleteBackward(sender) }) else { return }
            let caret = selectedRange().location
            if caret == NSMaxRange(space.closing) {
                select(NSRange(location: space.closing.location, length: 0))
            } else {
                spaceAfterStyle = (space.closing, caret)
            }
            return
        }

        let line = lineContentRange(at: start.location)
        let characters = StyledCharacter.characters(of: attributedString(), in: line)
        var caret = start.location - line.location
        while caret > 0, let syntax = characters[caret - 1].syntax, syntax != .heading {
            caret -= 1
        }
        let isEmptyHeading = caret > 1 && caret == characters.count
            && characters[caret - 1].isWhitespace
            && characters[..<(caret - 1)].allSatisfy { $0.value == 0x23 }
        if isEmptyHeading || (caret > 0 && characters[caret - 1].syntax == .heading) {
            replaceCharacters(
                in: NSRange(location: line.location, length: caret),
                withSourceText: ""
            )
            return
        }
        if line.location + caret != start.location {
            select(NSRange(location: line.location + caret, length: 0))
        }
        let removed = caret > 0 ? characters[caret - 1].traits.intersection(.emphasis) : []
        keepingRepairedCaret { super.deleteBackward(sender) }

        // Without the last styled letter there is no marker left to type into.
        let location = selectedRange().location
        guard !removed.isEmpty, spaceAfterStyle == nil else { return }
        let missing = removed.subtracting(traitsForTyping(at: location))
        pendingInlineStyles = MarkdownInlineStyle.allCases.filter { missing.contains($0.trait) }
        pendingInlineStyleLocation = location
    }

    override func deleteForward(_ sender: Any?) {
        let caret = selectedRange()
        if caret.length == 0, !hasMarkedText(), let hidden = hiddenSyntaxRange(at: caret.location) {
            select(NSRange(location: NSMaxRange(hidden), length: 0))
        }
        keepingRepairedCaret { super.deleteForward(sender) }
    }

    /// The styles that text typed at `location` gets from its neighbours.
    private func traitsForTyping(at location: Int) -> InlineTraits {
        let line = StyledCharacter.characters(
            of: attributedString(),
            in: lineContentRange(at: location)
        )
        let left = line.last { $0.location < location }
        let right = line.first { $0.location >= location }
        let neighbour = left?.syntax == .style ? right : left
        guard let neighbour, neighbour.syntax != .style else { return [] }
        return neighbour.traits.intersection(.emphasis)
    }

    /// The hidden `# ` of a title when `location` is at its start or its end.
    private func headingPrefix(at location: Int) -> NSRange? {
        let line = lineContentRange(at: location)
        let length = StyledCharacter.characters(of: attributedString(), in: line)
            .prefix { $0.syntax == .heading }.count
        guard length > 0, location - line.location <= length else { return nil }
        return NSRange(location: line.location, length: length)
    }

    /// The hidden `*` of italic text at the start of a line is not a bullet.
    private func followsStyleMarker(_ location: Int) -> Bool {
        location > 0 && attributedString().attribute(
            MarkdownStyling.hiddenSyntaxKindAttribute,
            at: location - 1,
            effectiveRange: nil
        ) as? Int == HiddenSyntaxKind.style.rawValue
    }

    /// Inserts text with its own styles. Characters from `start` up to the caret get them too.
    private func insert(
        _ inserted: String,
        at caret: Int,
        traits: InlineTraits,
        stylingFrom start: Int
    ) {
        let line = lineContentRange(at: caret)
        var characters = StyledCharacter.characters(of: attributedString(), in: line)
            .filter { $0.syntax != .style }
        let index = characters.firstIndex { $0.location >= caret } ?? characters.count
        for index in characters[..<index].indices where characters[index].location >= start {
            characters[index].traits.formUnion(traits)
        }
        let new = inserted.utf16.map {
            StyledCharacter(value: $0, location: caret, traits: traits, syntax: nil)
        }
        characters.insert(contentsOf: new, at: index)
        let rewritten = StyledLine.writing(characters)
        replaceLine(line, with: rewritten.source)
        select(NSRange(
            location: line.location + rewritten.ends[index + new.count - 1],
            length: 0
        ))
        didChangeText()
    }

    /// Moves a caret that sits before hidden closing markers at the end of its
    /// line past them, so a line break never splits `**word|**`.
    func moveCaretPastTrailingHiddenSyntax() {
        let selection = selectedRange()
        guard selection.location != NSNotFound, selection.length == 0 else { return }
        let target = locationPastTrailingHiddenSyntax(selection.location)
        if target != selection.location {
            setSelectedRange(NSRange(location: target, length: 0))
        }
    }

    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        var range = replacementRange.location == NSNotFound ? selectedRange() : replacementRange
        let styles = pendingInlineStyles
        let stylesApply = range.length == 0 && range.location == pendingInlineStyleLocation
        let space = spaceAfterStyle(endingAt: range.location)
        pendingInlineStyles.removeAll()
        spaceAfterStyle = nil
        if let inserted = Self.stringValue(of: insertString),
           range.location != NSNotFound,
           NSMaxRange(range) <= attributedString().length,
           !hasMarkedText() {
            if range.length == 0, let heading = headingPrefix(at: range.location) {
                // Text belongs to the title. A line break moves the whole title down.
                range.location = inserted.contains(where: \.isNewline)
                    ? heading.location
                    : NSMaxRange(heading)
                select(range)
            }
            if inserted.contains(where: \.isNewline) {
                if range.length == 0 {
                    range.location = locationPastTrailingHiddenSyntax(range.location)
                    select(range)
                    keepingRepairedCaret {
                        super.insertText(insertString, replacementRange: range)
                    }
                    return
                }
            } else if stylesApply, !styles.isEmpty, !inserted.isEmpty {
                if inserted.allSatisfy(\.isWhitespace) {
                    // Markers cannot open before whitespace; keep waiting.
                    super.insertText(insertString, replacementRange: range)
                    pendingInlineStyles = styles
                    pendingInlineStyleLocation = selectedRange().location
                    return
                }
                insert(
                    inserted,
                    at: range.location,
                    traits: traitsForTyping(at: range.location).symmetricDifference(
                        InlineTraits(styles.map(\.trait))
                    ),
                    stylingFrom: range.location
                )
                return
            } else if range.length == 0, !inserted.isEmpty {
                let isSpace = inserted.allSatisfy(\.isWhitespace)
                if let space {
                    if isSpace {
                        if !keepingRepairedCaret({
                            super.insertText(insertString, replacementRange: range)
                        }) {
                            spaceAfterStyle = (space.closing, selectedRange().location)
                        }
                        return
                    }
                    insert(
                        inserted,
                        at: range.location,
                        traits: traitsForTyping(at: space.closing.location),
                        stylingFrom: NSMaxRange(space.closing)
                    )
                    return
                }
                if isSpace, let closing = MarkdownInlineStyle.allCases.lazy.compactMap({
                    self.closingSyntaxRange(for: $0, at: range.location)
                }).first {
                    // Closing markers do not work after a space.
                    let end = NSRange(location: NSMaxRange(closing), length: 0)
                    setSelectedRange(end)
                    if !keepingRepairedCaret({
                        super.insertText(insertString, replacementRange: end)
                    }) {
                        spaceAfterStyle = (closing, selectedRange().location)
                    }
                    return
                }
            }
        }
        guard let inserted = Self.stringValue(of: insertString),
              !inserted.contains(where: \.isNewline),
              range.location != NSNotFound,
              NSMaxRange(range) <= attributedString().length,
              !followsStyleMarker(range.location),
              let conversion = automaticListLineConversion(
                inserting: inserted,
                replacing: range
              ) else {
            isTyping = true
            keepingRepairedCaret {
                super.insertText(insertString, replacementRange: range)
            }
            isTyping = false
            return
        }

        super.insertText(
            conversion.projection.attributedString,
            replacementRange: conversion.lineRange
        )
        setSelectedRange(NSRange(location: conversion.caretLocation, length: 0))
    }

    func replaceCharacters(
        in range: NSRange,
        withSourceText source: String,
        repairsStyles: Bool = false
    ) {
        let replacement = attributedPresentation(for: source)
        guard shouldChangeText(in: range, replacementString: replacement.string) else { return }
        if !repairsStyles { lastChange = nil }
        textStorage?.replaceCharacters(in: range, with: replacement)
        select(NSRange(location: range.location + replacement.length, length: 0))
        didChangeText()
    }

    private static func project(
        _ source: String,
        baseFont: NSFont,
        tintColor: NSColor
    ) -> CheckboxTextProjection {
        let input = source as NSString
        let output = NSMutableAttributedString()
        var canonicalSource = ""
        var inputReplacements: [CheckboxOffsetReplacement] = []
        var inputLocation = 0

        while inputLocation < input.length {
            let lineRange = input.lineRange(for: NSRange(location: inputLocation, length: 0))
            let rawLine = input.substring(with: lineRange) as NSString
            var contentLength = rawLine.length
            while contentLength > 0,
                  [0x0A, 0x0D].contains(rawLine.character(at: contentLength - 1)) {
                contentLength -= 1
            }
            let line = rawLine.substring(to: contentLength) as NSString
            let lineEnding = rawLine.substring(from: contentLength)

            if let list = AutomaticListLine.parse(line), list.isCheckbox {
                let indentation = line.substring(to: list.indentationLength)
                let content = line.substring(
                    from: list.indentationLength + list.markerLength
                )
                let cell = CheckboxAttachmentCell(
                    isChecked: list.isChecked,
                    tintColor: tintColor,
                    baseFont: baseFont
                )
                let hangingIndent = renderedWidth(of: indentation, font: baseFont)
                    + cell.cellSize.width
                    + renderedWidth(of: " ", font: baseFont)
                let style = paragraphStyle(
                    for: baseFont,
                    hangingIndent: hangingIndent
                )
                let displayMarkerLocation = output.length + (indentation as NSString).length
                append(indentation, to: output, font: baseFont, paragraphStyle: style)
                output.append(attachmentString(
                    cell: cell,
                    paragraphStyle: style
                ))
                append(" ", to: output, font: baseFont, paragraphStyle: style)
                append(
                    content + lineEnding,
                    to: output,
                    font: baseFont,
                    paragraphStyle: style
                )

                let markdownMarker = list.isChecked ? "- [x] " : "- [ ] "
                canonicalSource += indentation + markdownMarker + content + lineEnding
                inputReplacements.append(CheckboxOffsetReplacement(
                    sourceRange: NSRange(
                        location: lineRange.location + list.indentationLength,
                        length: list.markerLength
                    ),
                    displayRange: NSRange(location: displayMarkerLocation, length: 2)
                ))
            } else if let list = AutomaticListLine.parse(line),
                      list.kind == .bulleted {
                let indentation = line.substring(to: list.indentationLength)
                let content = line.substring(
                    from: list.indentationLength + list.markerLength
                )
                append(indentation + "• " + content + lineEnding, to: output, font: baseFont)
                canonicalSource += indentation + "* " + content + lineEnding
            } else {
                let raw = rawLine as String
                append(raw, to: output, font: baseFont)
                canonicalSource += raw
            }
            inputLocation = NSMaxRange(lineRange)
        }

        let codeBlocks = MarkdownStyling.apply(
            to: output,
            baseFont: baseFont,
            tintColor: tintColor
        )
        return CheckboxTextProjection(
            attributedString: output,
            canonicalSource: canonicalSource,
            inputToDisplayMap: CheckboxCoordinateMap(replacements: inputReplacements),
            codeBlocks: codeBlocks
        )
    }

    private static func append(
        _ string: String,
        to output: NSMutableAttributedString,
        font: NSFont,
        paragraphStyle: NSParagraphStyle? = nil
    ) {
        output.append(NSAttributedString(
            string: string,
            attributes: [
                .font: font,
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: paragraphStyle ?? Self.paragraphStyle(for: font),
            ]
        ))
    }

    private static func attachmentString(
        cell: CheckboxAttachmentCell,
        paragraphStyle: NSParagraphStyle
    ) -> NSAttributedString {
        let attachment = NSTextAttachment()
        attachment.attachmentCell = cell
        let attributed = NSMutableAttributedString(attachment: attachment)
        attributed.addAttribute(
            .paragraphStyle,
            value: paragraphStyle,
            range: NSRange(location: 0, length: attributed.length)
        )
        return attributed
    }

    private static func paragraphStyle(
        for font: NSFont,
        hangingIndent: CGFloat = 0
    ) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        style.lineSpacing = max(3, round(font.pointSize * 0.28))
        style.firstLineHeadIndent = 0
        style.headIndent = ceil(hangingIndent)
        return style
    }

    private static func renderedWidth(of string: String, font: NSFont) -> CGFloat {
        (string as NSString).size(withAttributes: [.font: font]).width
    }

    private func applyCheckboxHangingIndents(baseFont: NSFont) {
        guard let textStorage else { return }
        let display = textStorage.string as NSString
        let fullRange = NSRange(location: 0, length: textStorage.length)
        var updates: [(range: NSRange, style: NSParagraphStyle)] = []
        textStorage.enumerateAttribute(.attachment, in: fullRange) { value, range, _ in
            guard let attachment = value as? NSTextAttachment,
                  let cell = attachment.attachmentCell as? CheckboxAttachmentCell else {
                return
            }
            let lineRange = display.lineRange(
                for: NSRange(location: range.location, length: 0)
            )
            let indentationRange = NSRange(
                location: lineRange.location,
                length: range.location - lineRange.location
            )
            let indentation = display.substring(with: indentationRange)
            let hangingIndent = Self.renderedWidth(of: indentation, font: baseFont)
                + cell.cellSize.width
                + Self.renderedWidth(of: " ", font: baseFont)
            updates.append((
                lineRange,
                Self.paragraphStyle(for: baseFont, hangingIndent: hangingIndent)
            ))
        }
        for update in updates {
            textStorage.addAttribute(
                .paragraphStyle,
                value: update.style,
                range: update.range
            )
        }
    }

    private func automaticListLineConversion(
        inserting inserted: String,
        replacing range: NSRange
    ) -> (lineRange: NSRange, projection: CheckboxTextProjection, caretLocation: Int)? {
        let display = attributedString()
        let displayString = display.string as NSString
        let lineRange = displayString.lineRange(
            for: NSRange(location: range.location, length: 0)
        )
        guard NSMaxRange(range) <= NSMaxRange(lineRange) else {
            return nil
        }
        let currentLine = display.attributedSubstring(from: lineRange)
        guard !currentLine.containsCheckboxAttachment else {
            return nil
        }

        let localRange = NSRange(
            location: range.location - lineRange.location,
            length: range.length
        )
        let line = displayString.substring(with: lineRange) as NSString
        let candidate = line.replacingCharacters(in: localRange, with: inserted)
        let projection = Self.project(
            candidate,
            baseFont: editorBaseFont,
            tintColor: checkboxTintColor
        )
        guard projection.attributedString.containsCheckboxAttachment
                || projection.attributedString.string != candidate else {
            return nil
        }

        let sourceCaret = localRange.location + (inserted as NSString).length
        let displayCaret = projection.inputToDisplayMap.displayRange(
            forSourceRange: NSRange(location: sourceCaret, length: 0)
        ).location
        return (
            lineRange,
            projection,
            lineRange.location + displayCaret
        )
    }

    private static func stringValue(of value: Any) -> String? {
        if let string = value as? String { return string }
        if let attributed = value as? NSAttributedString { return attributed.string }
        return nil
    }

    private func locationPastTrailingHiddenSyntax(_ location: Int) -> Int {
        let string = attributedString().string as NSString
        guard location < string.length else { return location }
        var lineEnd = 0
        var contentsEnd = 0
        string.getLineStart(
            nil,
            end: &lineEnd,
            contentsEnd: &contentsEnd,
            for: NSRange(location: location, length: 0)
        )
        guard location < contentsEnd,
              let hidden = hiddenSyntaxRange(at: location),
              NSMaxRange(hidden) >= contentsEnd else {
            return location
        }
        return contentsEnd
    }

    /// The hidden closing markers of `style` that start at `location`, when the
    /// caret is at the end of styled text rather than before an opening marker.
    private func closingSyntaxRange(for style: MarkdownInlineStyle, at location: Int) -> NSRange? {
        let text = attributedString()
        guard location > 0,
              let hidden = hiddenSyntaxRange(at: location),
              hidden.location == location else { return nil }
        let previous = (text.string as NSString).character(at: location - 1)
        guard let scalar = Unicode.Scalar(previous),
              !CharacterSet.whitespacesAndNewlines.contains(scalar) else { return nil }
        let syntax = (text.string as NSString).substring(with: hidden)
        guard style.markerPairs.contains(where: { syntax.hasPrefix($0.closing) }) else {
            return nil
        }
        // Opening markers look the same, but close nothing before them.
        let lineStart = (text.string as NSString)
            .lineRange(for: NSRange(location: location, length: 0)).location
        let line = NSMutableAttributedString(attributedString: text.attributedSubstring(
            from: NSRange(location: lineStart, length: NSMaxRange(hidden) - lineStart)
        ))
        _ = MarkdownStyling.apply(to: line, baseFont: editorBaseFont, tintColor: checkboxTintColor)
        guard line.attribute(
            MarkdownStyling.hiddenSyntaxAttribute,
            at: location - lineStart,
            effectiveRange: nil
        ) != nil else { return nil }
        return hidden
    }

    private func hiddenSyntaxRange(at characterIndex: Int) -> NSRange? {
        let text = attributedString()
        guard characterIndex >= 0, characterIndex < text.length else { return nil }
        var range = NSRange()
        guard text.attribute(
            MarkdownStyling.hiddenSyntaxAttribute,
            at: characterIndex,
            longestEffectiveRange: &range,
            in: NSRange(location: 0, length: text.length)
        ) != nil else { return nil }
        return range
    }

    private func checkboxCharacterIndex(atWindowPoint windowPoint: NSPoint) -> Int? {
        guard let layoutManager, let textContainer, layoutManager.numberOfGlyphs > 0 else {
            return nil
        }
        let localPoint = convert(windowPoint, from: nil)
        let containerPoint = NSPoint(
            x: localPoint.x - textContainerOrigin.x,
            y: localPoint.y - textContainerOrigin.y
        )
        let glyphIndex = layoutManager.glyphIndex(
            for: containerPoint,
            in: textContainer,
            fractionOfDistanceThroughGlyph: nil
        )
        guard glyphIndex < layoutManager.numberOfGlyphs else { return nil }

        let characterIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
        guard characterIndex < attributedString().length,
              let attachment = attributedString().attribute(
                .attachment,
                at: characterIndex,
                effectiveRange: nil
              ) as? NSTextAttachment,
              attachment.attachmentCell is CheckboxAttachmentCell else {
            return nil
        }

        let glyphBounds = layoutManager.boundingRect(
            forGlyphRange: NSRange(location: glyphIndex, length: 1),
            in: textContainer
        ).offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        return glyphBounds.contains(localPoint) ? characterIndex : nil
    }

    private func serializeCurrentText() -> SerializedCheckboxText {
        Self.serialize(attributedString())
    }

    private static func serialize(_ attributed: NSAttributedString) -> SerializedCheckboxText {
        let display = attributed.string as NSString
        let fullRange = NSRange(location: 0, length: attributed.length)
        var attachments: [(range: NSRange, cell: CheckboxAttachmentCell)] = []
        attributed.enumerateAttribute(.attachment, in: fullRange) { value, range, _ in
            guard let attachment = value as? NSTextAttachment,
                  let cell = attachment.attachmentCell as? CheckboxAttachmentCell else {
                return
            }
            attachments.append((range, cell))
        }

        var source = ""
        var plainText = ""
        var sourceLocation = 0
        var cursor = 0
        var replacements: [CheckboxOffsetReplacement] = []
        for item in attachments {
            guard item.range.location >= cursor else { continue }
            let prefixRange = NSRange(
                location: cursor,
                length: item.range.location - cursor
            )
            let prefix = display.substring(with: prefixRange)
            source += prefix
            plainText += prefix
            sourceLocation += prefixRange.length

            var displayMarkerLength = item.range.length
            let afterAttachment = NSMaxRange(item.range)
            if afterAttachment < display.length,
               display.character(at: afterAttachment) == 0x20 {
                displayMarkerLength += 1
            }

            let markdownMarker = item.cell.isChecked ? "- [x] " : "- [ ] "
            let unicodeMarker = item.cell.isChecked ? "☑" : "☐"
            source += markdownMarker
            plainText += unicodeMarker
            if displayMarkerLength > item.range.length {
                plainText += " "
            }
            replacements.append(CheckboxOffsetReplacement(
                sourceRange: NSRange(
                    location: sourceLocation,
                    length: (markdownMarker as NSString).length
                ),
                displayRange: NSRange(
                    location: item.range.location,
                    length: displayMarkerLength
                )
            ))
            sourceLocation += (markdownMarker as NSString).length
            cursor = item.range.location + displayMarkerLength
        }

        if cursor < display.length {
            let suffix = display.substring(from: cursor)
            source += suffix
            plainText += suffix
        }
        return SerializedCheckboxText(
            source: markdownBullets(in: source),
            plainText: plainText,
            map: CheckboxCoordinateMap(replacements: replacements)
        )
    }

    private static func markdownBullets(in text: String) -> String {
        let input = text as NSString
        let output = NSMutableString()
        var location = 0
        while location < input.length {
            let lineRange = input.lineRange(for: NSRange(location: location, length: 0))
            let rawLine = input.substring(with: lineRange) as NSString
            var contentLength = rawLine.length
            while contentLength > 0,
                  [0x0A, 0x0D].contains(rawLine.character(at: contentLength - 1)) {
                contentLength -= 1
            }
            let line = rawLine.substring(to: contentLength) as NSString
            let lineEnding = rawLine.substring(from: contentLength)
            if let list = AutomaticListLine.parse(line), list.kind == .bulleted {
                let indentation = line.substring(to: list.indentationLength)
                let content = line.substring(
                    from: list.indentationLength + list.markerLength
                )
                output.append(indentation + "* " + content + lineEnding)
            } else {
                output.append(rawLine as String)
            }
            location = NSMaxRange(lineRange)
        }
        return output as String
    }
}

private extension NSAttributedString {
    var containsCheckboxAttachment: Bool {
        var found = false
        enumerateAttribute(
            .attachment,
            in: NSRange(location: 0, length: length),
            options: [.longestEffectiveRangeNotRequired]
        ) { value, _, stop in
            guard let attachment = value as? NSTextAttachment,
                  attachment.attachmentCell is CheckboxAttachmentCell else {
                return
            }
            found = true
            stop.pointee = true
        }
        return found
    }
}

/// Keeps the slim scroller. AppKit switches a scroll view back to the wide style when a
/// mouse is connected, which also narrows the text.
private final class SlimScrollView: NSScrollView {
    override var scrollerStyle: NSScroller.Style {
        get { .overlay }
        set { super.scrollerStyle = .overlay }
    }
}
