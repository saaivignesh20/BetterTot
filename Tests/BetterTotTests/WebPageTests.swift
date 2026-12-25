import XCTest
@testable import BetterTot

final class WebPageTests: XCTestCase {
    private let url = URL(string: "https://example.com/post")!

    func testFindsTypedLinksAndLeavesTheOtherWords() {
        for (typed, address, other) in [
            ("https://example.com/a?b=1", "https://example.com/a?b=1", ""),
            ("http://example.com/a", "https://example.com/a", ""),
            ("apple.com/mac what does it cost?", "https://apple.com/mac", "what does it cost?"),
            ("see www.example.com later", "https://www.example.com", "see later"),
        ] {
            let link = TypedLink(in: typed)
            XCTAssertEqual(link?.url.absoluteString, address, typed)
            XCTAssertEqual(link?.otherText, other, typed)
        }
        for typed in [
            "", "buy milk", "rename notes.md", "tea and/or coffee", "mail sam@example.com",
            "file:///etc/passwd", "https://user:secret@example.com/a", "javascript:alert(1)",
        ] {
            XCTAssertNil(TypedLink(in: typed), typed)
        }
    }

    func testReadsTheArticleWithoutThePageAroundIt() {
        let body = String(repeating: "Real words. ", count: 30)
        let page = WebPageReader.parse("""
            <html><head><title> A &amp; B
             &#8211; Site </title><style>p { color: red }</style></head>
            <body><nav>Menu</nav><script>var x = "<p>no</p>";</script><!-- hidden -->
            <p>Outside</p>
            <ARTICLE class="x"><h1>Caf&eacute; &lt;b&gt;</h1><p>One<br>Two &copy; &unknown; R&D</p>
            <p>\(body)</p></ARTICLE><footer>Imprint</footer></body></html>
            """, url: url)
        XCTAssertEqual(page.title, "A & B – Site")
        XCTAssertTrue(page.text.hasPrefix("Café <b>\nOne\nTwo © &unknown; R&D\nReal words."))
        for hidden in ["Menu", "Imprint", "Outside", "hidden", "var x", "color"] {
            XCTAssertFalse(page.text.contains(hidden), hidden)
        }
        XCTAssertTrue(page.hasReadableText)
    }

    func testPagesWithoutTextAndVeryLongPages() {
        let empty = WebPageReader.parse("<div id=root></div><script>app()</script>", url: url)
        XCTAssertEqual(empty.title, "example.com")
        XCTAssertFalse(empty.hasReadableText)
        let long = WebPageReader.parse("<p>\(String(repeating: "a", count: 90_000))", url: url)
        XCTAssertEqual(long.text.count, WebPage.maximumTextLength)
    }

    func testPageTitlesCannotBreakOutOfTheLink() {
        let page = WebPage(
            url: URL(string: "https://example.com/a_(b)")!,
            title: "x](https://evil.example) [y",
            text: ""
        )
        XCTAssertEqual(
            page.markdownLink,
            "[x(https://evil.example) y](https://example.com/a_%28b%29)"
        )
    }
}
