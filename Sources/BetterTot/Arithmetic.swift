import Foundation

/// The on-device model picks the right numbers from a note but often adds them up wrong,
/// so it writes the calculation and the app works out the result.
enum Arithmetic {
    /// Replaces everything after the first "=" with the exact result. Text that is not a
    /// plain calculation comes back unchanged.
    static func correctingTotal(in text: String) -> String {
        let calculation = text.prefix { $0 != "=" }.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = evaluate(calculation), value.isFinite else { return text }
        let total = value.formatted(
            .number.precision(.fractionLength(0...2)).grouping(.never)
                .locale(Locale(identifier: "en_US_POSIX"))
        )
        return "\(calculation) = \(total)"
    }

    /// Handles + - × ÷ and parentheses. Returns nil for anything else.
    static func evaluate(_ expression: String) -> Double? {
        var rest = expression.filter { !$0.isWhitespace && $0 != "," }[...]

        func number() -> Double? {
            if rest.first == "(" {
                rest.removeFirst()
                guard let value = sum(), rest.first == ")" else { return nil }
                rest.removeFirst()
                return value
            }
            let digits = rest.prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
            rest.removeFirst(digits.count)
            return Double(digits)
        }
        func product() -> Double? {
            guard var value = number() else { return nil }
            while let sign = rest.first, "*×x/÷".contains(sign) {
                rest.removeFirst()
                guard let next = number() else { return nil }
                value = "/÷".contains(sign) ? value / next : value * next
            }
            return value
        }
        func sum() -> Double? {
            guard var value = product() else { return nil }
            while let sign = rest.first, "+-−".contains(sign) {
                rest.removeFirst()
                guard let next = product() else { return nil }
                value = sign == "+" ? value + next : value - next
            }
            return value
        }

        guard let value = sum(), rest.isEmpty else { return nil }
        return value
    }
}
