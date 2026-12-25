import Foundation

/// The readable text of a web page the person asked for.
struct WebPage: Equatable, Sendable {
    let url: URL
    let title: String
    let text: String

    /// Below this, a page is a login form or needs JavaScript.
    static let minimumTextLength = 200
    /// Enough for a long article, and about ten parts for the on-device model.
    static let maximumTextLength = 30_000

    var hasReadableText: Bool { text.count >= Self.minimumTextLength }

    /// A Markdown link that the page cannot break out of.
    var markdownLink: String {
        let title = title.filter { !"[]".contains($0) }
        let address = url.absoluteString
            .replacingOccurrences(of: "(", with: "%28")
            .replacingOccurrences(of: ")", with: "%29")
        return "[\(title)](\(address))"
    }
}

/// A web address inside what the person typed, and the words around it.
struct TypedLink: Equatable {
    let url: URL
    let otherText: String

    init?(in text: String) {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let whole = NSRange(text.startIndex..., in: text)
        for match in detector?.matches(in: text, range: whole) ?? [] {
            guard let range = Range(match.range, in: text), let found = match.url,
                  ["http", "https"].contains(found.scheme?.lowercased()),
                  found.user == nil, found.password == nil,
                  var parts = URLComponents(url: found, resolvingAgainstBaseURL: false) else {
                continue
            }
            // "notes.md" looks like an address too, so a bare name is not enough.
            let typed = text[range]
            guard typed.contains("/") || typed.lowercased().hasPrefix("www.") else { continue }
            // macOS blocks plain HTTP for apps.
            parts.scheme = "https"
            guard let url = parts.url else { continue }
            self.url = url
            otherText = text.replacingCharacters(in: range, with: " ")
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return
        }
        return nil
    }
}

enum WebPageError: LocalizedError, Equatable {
    case unreachable
    case notText
    case noReadableText

    var errorDescription: String? {
        switch self {
        case .unreachable: "This page could not be opened."
        case .notText: "This link is not a web page with text."
        case .noReadableText: "This page shows no text without signing in or running scripts."
        }
    }
}

enum WebPageReader {
    private static let maximumBytes = 3 * 1024 * 1024

    /// Contacts only the site in the link. Sends and keeps no cookies.
    static func read(_ url: URL) async throws -> WebPage {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 20
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url)
        request.setValue("text/html, text/plain;q=0.9", forHTTPHeaderField: "Accept")
        // Some sites refuse unknown clients.
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 "
                + "(KHTML, like Gecko) Version/18.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        let bytes: URLSession.AsyncBytes, response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch let error as URLError where error.code != .cancelled {
            throw WebPageError.unreachable
        }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw WebPageError.unreachable
        }
        let type = http.mimeType ?? "text/html"
        guard ["text/html", "application/xhtml+xml", "text/plain"].contains(type) else {
            throw WebPageError.notText
        }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count == maximumBytes { break }
        }
        let source = decode(data, encodingName: http.textEncodingName)
        // Links to a redirect should be saved as the page they lead to.
        let finalURL = http.url ?? url
        return type == "text/plain"
            ? WebPage(
                url: finalURL,
                title: finalURL.lastPathComponent,
                text: String(source.prefix(WebPage.maximumTextLength))
            )
            : parse(source, url: finalURL)
    }

    private static func decode(_ data: Data, encodingName: String?) -> String {
        if let encodingName {
            let encoding = CFStringConvertIANACharSetNameToEncoding(encodingName as CFString)
            if encoding != kCFStringEncodingInvalidId,
               let text = String(data: data, encoding: String.Encoding(
                   rawValue: CFStringConvertEncodingToNSStringEncoding(encoding)
               )) {
                return text
            }
        }
        return String(decoding: data, as: UTF8.self)
    }

    static func parse(_ html: String, url: URL) -> WebPage {
        let title = firstMatch("<title[^>]*>(.*?)</title>", in: html).map(plainText) ?? ""
        var body = html
        for tag in ["script", "style", "noscript", "svg", "template", "head", "nav", "footer", "aside", "form"] {
            body = replace("<\(tag)\\b[^>]*>.*?</\(tag)\\s*>", in: body, with: " ")
        }
        body = replace("<!--.*?-->", in: body, with: " ")
        // The article without the page around it, when the page marks one.
        for tag in ["article", "main"] {
            if let part = firstMatch("<\(tag)\\b[^>]*>(.*)</\(tag)\\s*>", in: body),
               plainText(part).count >= WebPage.minimumTextLength {
                body = part
                break
            }
        }
        return WebPage(
            url: url,
            title: title.isEmpty ? url.host ?? url.absoluteString : title,
            text: String(plainText(body).prefix(WebPage.maximumTextLength))
        )
    }

    private static func plainText(_ html: String) -> String {
        let source = replace("\\s+", in: html, with: " ")
        let lines = replace(
            "</?(p|div|br|li|ul|ol|h[1-6]|tr|table|section|article|blockquote|pre|dt|dd)\\b[^>]*>",
            in: source,
            with: "\n"
        )
        return unescape(replace("<[^>]+>", in: lines, with: " "))
            .split(whereSeparator: \.isNewline)
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    private static let entities = [
        "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "amp": "&",
        "ndash": "–", "mdash": "—", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”",
        "hellip": "…", "bull": "•", "middot": "·", "copy": "©", "reg": "®", "trade": "™",
        "euro": "€", "pound": "£", "yen": "¥", "cent": "¢", "times": "×", "deg": "°",
        "eacute": "é", "egrave": "è", "aacute": "á", "ouml": "ö", "uuml": "ü", "auml": "ä",
    ]

    private static func unescape(_ text: String) -> String {
        var result = ""
        var rest = text[...]
        while let start = rest.firstIndex(of: "&") {
            result += rest[..<start]
            rest = rest[start...]
            guard let end = rest.prefix(12).firstIndex(of: ";") else {
                result += "&"
                rest = rest.dropFirst()
                continue
            }
            let name = rest[rest.index(after: start)..<end]
            let number = name.hasPrefix("#x") || name.hasPrefix("#X")
                ? UInt32(name.dropFirst(2), radix: 16)
                : name.hasPrefix("#") ? UInt32(name.dropFirst()) : nil
            if let value = entities[String(name)]
                ?? number.flatMap(Unicode.Scalar.init).map({ String(Character($0)) }) {
                result += value
                rest = rest[rest.index(after: end)...]
            } else {
                result += "&"
                rest = rest.dropFirst()
            }
        }
        return result + rest
    }

    private static func regex(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(
            pattern: pattern,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        )
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        regex(pattern)?
            .firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
            .flatMap { Range($0.range(at: 1), in: text) }
            .map { String(text[$0]) }
    }

    private static func replace(_ pattern: String, in text: String, with value: String) -> String {
        regex(pattern)?.stringByReplacingMatches(
            in: text,
            range: NSRange(text.startIndex..., in: text),
            withTemplate: value
        ) ?? text
    }
}
