import Foundation

enum PersianTextNormalizer {
    private static let zwnj = "\u{200C}"

    /// Cleans up Arabic variants, spacing around punctuation, and common Persian ZWNJ rules.
    static func normalize(_ input: String, customReplacements: [String: String] = [:]) -> String {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }

        // 1. Arabic characters -> standard Persian
        text = text
            .replacingOccurrences(of: "ي", with: "ی")
            .replacingOccurrences(of: "ك", with: "ک")
            .replacingOccurrences(of: "ة", with: "ه")

        // 2. Collapse repeated whitespace
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)

        // 3. Common half-space (ZWNJ) fixes for می / نمی prefixes
        let prefixPattern = "\\b(ن?می)\\s+"
        text = text.replacingOccurrences(
            of: prefixPattern,
            with: "$1\(zwnj)",
            options: .regularExpression
        )

        // 4. Clean spaces before Persian/Latin punctuation
        text = text.replacingOccurrences(
            of: "\\s+([،؛؟!.:,;?])",
            with: "$1",
            options: .regularExpression
        )

        // 5. Custom domain dictionary replacements
        for (wrong, right) in customReplacements {
            text = text.replacingOccurrences(of: wrong, with: right)
        }

        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
