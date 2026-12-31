import AppKit
import XCTest
@testable import BetterTot

@MainActor
final class MarkdownStylingTests: XCTestCase {
    private let baseFont = NSFont.systemFont(ofSize: 14)
    private let tint = NSColor.systemOrange

    private func render(_ source: String) -> NSAttributedString {
        let text = NSMutableAttributedString(string: source)
        MarkdownStyling.apply(to: text, baseFont: baseFont, tintColor: tint)
        return text
    }

    /// The text a reader sees: every character not marked as hidden syntax.
    private func visible(_ text: NSAttributedString) -> String {
        var result = ""
        text.enumerateAttribute(
            MarkdownStyling.hiddenSyntaxAttribute,
            in: NSRange(location: 0, length: text.length)
        ) { value, range, _ in
            if value == nil { result += (text.string as NSString).substring(with: range) }
        }
        return result
    }

    private func traits(of needle: String, in text: NSAttributedString) -> NSFontDescriptor.SymbolicTraits {
        let location = (text.string as NSString).range(of: needle).location
        let font = text.attribute(.font, at: location, effectiveRange: nil) as? NSFont
        return font?.fontDescriptor.symbolicTraits ?? []
    }

    func testIntrawordUnderscoresAndBareURLsStayLiteral() {
        let text = render("rename snake_case_name and see https://ex.com/a_b_c.")

        XCTAssertEqual(visible(text), "rename snake_case_name and see https://ex.com/a_b_c.")
        XCTAssertFalse(traits(of: "case", in: text).contains(.italic))
        let urlLocation = (text.string as NSString).range(of: "https").location
        XCTAssertEqual(
            text.attribute(.link, at: urlLocation, effectiveRange: nil) as? URL,
            URL(string: "https://ex.com/a_b_c")
        )
        XCTAssertNil(text.attribute(.link, at: text.length - 1, effectiveRange: nil))
    }

    func testNestedEmphasisCombinesTraits() {
        let text = render("***both*** and **bold *mixed* bold**")

        XCTAssertEqual(visible(text), "both and bold mixed bold")
        XCTAssertTrue(traits(of: "both", in: text).contains([.bold, .italic]))
        XCTAssertTrue(traits(of: "mixed", in: text).contains([.bold, .italic]))
        XCTAssertTrue(traits(of: "bold", in: text).contains(.bold))
        XCTAssertFalse(traits(of: "bold", in: text).contains(.italic))
    }

    func testMarkersNextToPunctuationStayHidden() {
        XCTAssertEqual(visible(render("**Note:**text and foo**(bar)**")), "Note:text and foo(bar)")
    }

    func testCodeSpansProtectTheirContents() {
        let text = render("use `**kwargs` and ``a ` b`` then **real**")

        XCTAssertEqual(visible(text), "use **kwargs and a ` b then real")
        XCTAssertTrue(traits(of: "kwargs", in: text).contains(.monoSpace))
        XCTAssertFalse(traits(of: "kwargs", in: text).contains(.bold))
        XCTAssertTrue(traits(of: "real", in: text).contains(.bold))
    }

    func testHeadingKeepsInlineMarkersHidden() throws {
        let text = render("## Plan **now**")
        let display = text.string as NSString

        XCTAssertEqual(visible(text), "Plan now")
        let marker = try XCTUnwrap(text.attribute(
            .font,
            at: display.range(of: "**").location,
            effectiveRange: nil
        ) as? NSFont)
        XCTAssertLessThan(marker.pointSize, 1)
        let heading = try XCTUnwrap(text.attribute(
            .font,
            at: display.range(of: "now").location,
            effectiveRange: nil
        ) as? NSFont)
        XCTAssertGreaterThan(heading.pointSize, baseFont.pointSize)
    }

    func testEscapesStrikethroughAndUnderline() {
        let text = render(#"\*not italic\* ~~gone~~ <u>under</u> ~5 min"#)

        XCTAssertEqual(visible(text), "*not italic* gone under ~5 min")
        XCTAssertFalse(traits(of: "not", in: text).contains(.italic))
        let display = text.string as NSString
        XCTAssertEqual(
            text.attribute(
                .strikethroughStyle,
                at: display.range(of: "gone").location,
                effectiveRange: nil
            ) as? Int,
            NSUnderlineStyle.single.rawValue
        )
        XCTAssertEqual(
            text.attribute(
                .underlineStyle,
                at: display.range(of: "under").location,
                effectiveRange: nil
            ) as? Int,
            NSUnderlineStyle.single.rawValue
        )
    }

    func testClosedFenceRendersCodeAndUnclosedFenceStaysText() {
        let closed = render("```\ndef __init__(self): **x**\n```\n**after**")

        XCTAssertTrue(traits(of: "def", in: closed).contains(.monoSpace))
        XCTAssertFalse(traits(of: "init", in: closed).contains(.bold))
        XCTAssertTrue(visible(closed).contains("__init__"))
        XCTAssertTrue(traits(of: "after", in: closed).contains(.bold))

        let open = render("```\n**still bold**")
        XCTAssertTrue(traits(of: "still", in: open).contains(.bold))
    }

    /// Edits restyle only the lines they affect, so the result must always match
    /// styling the same text from scratch.
    func testEditsMatchStylingFromScratch() {
        let source = "**a** b\n```\n*code*\n```\n*tail* `x`\n~~~\n_y_\n~~~\nend"
        let edits: [(find: String, replacement: String)] = [
            ("b\n", "b"),
            ("** b", "\n** b"),
            ("```\n*code*", "``\n*code*"),
            ("*code*\n```", "*code*\n``"),
            ("*code*", "```\n*code*"),
            ("*tail*", "```\n*tail*"),
            ("end", "**end**"),
            (source, ""),
        ]
        for edit in edits {
            let (_, view) = CheckboxTextView.makeScrollable()
            view.setSourceText(source, baseFont: baseFont, tintColor: tint)
            let range = (view.string as NSString).range(of: edit.find)
            view.insertText(edit.replacement, replacementRange: range)

            let edited = view.attributedString()
            let fresh = render(edited.string)
            for key in [
                NSAttributedString.Key.font,
                .foregroundColor,
                MarkdownStyling.hiddenSyntaxAttribute,
                MarkdownStyling.inlineCodeAttribute,
            ] {
                for index in 0..<fresh.length {
                    let actual = edited.attribute(key, at: index, effectiveRange: nil) as? NSObject
                    let expected = fresh.attribute(key, at: index, effectiveRange: nil) as? NSObject
                    XCTAssertEqual(actual, expected, "\(edit.find) \(key.rawValue) at \(index)")
                }
            }
        }
    }

    func testItalicKeepsTheFontFamilyWhenItHasNoItalicFace() throws {
        let typewriter = try XCTUnwrap(NSFont(name: "AmericanTypewriter", size: 14))
        let (_, view) = CheckboxTextView.makeScrollable()
        view.setSourceText("*slanted*", baseFont: typewriter, tintColor: tint)

        let font = try XCTUnwrap(
            view.attributedString().attribute(.font, at: 2, effectiveRange: nil) as? NSFont
        )
        XCTAssertEqual(font.familyName, typewriter.familyName)
        XCTAssertEqual(font.pointSize, 14, accuracy: 0.01)
        XCTAssertGreaterThan(font.matrix[2], 0)
    }

    func testUnmatchedDelimitersStayVisible() {
        for source in ["2 * 3 * 4", "**open", "a ** b", "****", "_ x _"] {
            XCTAssertEqual(visible(render(source)), source)
        }
    }
}
