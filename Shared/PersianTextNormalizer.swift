import Foundation

/// Normalizes Persian speech-to-text output:
/// - Arabic character variants -> standard Persian
/// - Optional Persian spoken formatting & punctuation commands
/// - Preserves intentional newlines (\n / \n\n) while collapsing horizontal whitespace
/// - Prefix ZWNJ (می / نمی) and suffix ZWNJ (ها/های/هایی..., تر/ترین, ام/ای/ایم/اید/اند after ه)
/// - Clean punctuation spacing
/// - Custom dictionary replacements (longest keys first)
enum PersianTextNormalizer {
    private static let zwnj = "\u{200C}"
    private static let wbStart = "(?<![\\p{L}\\p{N}_])"
    private static let wbEnd = "(?![\\p{L}\\p{N}_])"

    private static let horizontalWhitespace = try! NSRegularExpression(pattern: "[ \\t\\r]+")
    private static let spacesAroundNewline = try! NSRegularExpression(pattern: "[ \\t]*\\n[ \\t]*")
    private static let excessNewlines = try! NSRegularExpression(pattern: "\\n{3,}")

    private static let miPrefix = try! NSRegularExpression(pattern: "\(wbStart)(ن?می)[ \\t]+")
    private static let haSuffix = try! NSRegularExpression(
        pattern: "(?<!\(wbStart)(?:به|در|از|با|تا|و|یا|که|را|هر|هم))[ \\t]+(ها(?:ی(?:ی|م|ت|ش|مان|تان|شان)?)?)\(wbEnd)"
    )
    private static let tarSuffix = try! NSRegularExpression(
        pattern: "(?<!\(wbStart)(?:به|در|از|با|تا|و|یا|که|را|هر|هم))[ \\t]+(ترین|تر)\(wbEnd)"
    )
    private static let heCliticSuffix = try! NSRegularExpression(
        pattern: "(?<=ه)[ \\t]+(ام|ای|ایم|اید|اند)\(wbEnd)"
    )

    private static let spaceBeforePunct = try! NSRegularExpression(pattern: "[ \\t]+([،؛؟!.:,;?\\)»])")
    private static let spaceAfterOpeningPunct = try! NSRegularExpression(pattern: "([\\(«])[ \\t]+")
    private static let spaceAfterPunctBeforeWord = try! NSRegularExpression(pattern: "([،؛؟!])([\\p{L}\\p{N}])")
    private static let duplicatePunctAcrossNewline = try! NSRegularExpression(
        pattern: "([،؛؟!.,:])([ \\t]*\\n)[ \\t]*[،؛.]+[ \\t]*"
    )

    private static let horizontalTrimChars = CharacterSet(charactersIn: " \t\r")

    static func normalize(
        _ input: String,
        customReplacements: [String: String] = [:],
        applyVoiceCommands: Bool = false,
        preserveBoundaryNewlines: Bool = false
    ) -> String {
        var text = preserveBoundaryNewlines
            ? input.trimmingCharacters(in: horizontalTrimChars)
            : input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }

        // 1. Arabic variants -> standard Persian
        text = text
            .replacingOccurrences(of: "ي", with: "ی")
            .replacingOccurrences(of: "ك", with: "ک")
            .replacingOccurrences(of: "ة", with: "ه")

        // 2. Collapse horizontal spaces (preserving explicit newlines)
        text = replace(horizontalWhitespace, in: text, with: " ")

        // 3. Optional spoken Persian formatting & punctuation commands
        if applyVoiceCommands {
            text = PersianVoiceCommands.apply(text)
            text = replace(horizontalWhitespace, in: text, with: " ")
        }

        // 4. Clean spaces around newlines and limit consecutive blank lines
        text = replace(spacesAroundNewline, in: text, with: "\n")
        text = replace(excessNewlines, in: text, with: "\n\n")
        text = replace(duplicatePunctAcrossNewline, in: text, with: "$1$2")

        // 5. Prefix ZWNJ (می / نمی)
        text = replace(miPrefix, in: text, with: "$1\(zwnj)")

        // 6. Suffix ZWNJ (ها / تر / ترین / ه‌ام...)
        text = replace(haSuffix, in: text, with: "\(zwnj)$1")
        text = replace(tarSuffix, in: text, with: "\(zwnj)$1")
        text = replace(heCliticSuffix, in: text, with: "\(zwnj)$1")

        // 7. Punctuation spacing
        text = replace(spaceBeforePunct, in: text, with: "$1")
        text = replace(spaceAfterOpeningPunct, in: text, with: "$1")
        text = replace(spaceAfterPunctBeforeWord, in: text, with: "$1 $2")

        // 8. Custom domain dictionary replacements (longest key first to avoid partial shadowing)
        if !customReplacements.isEmpty {
            let sortedEntries = customReplacements
                .filter { !$0.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .sorted { $0.key.count > $1.key.count }
            for (wrong, right) in sortedEntries {
                text = text.replacingOccurrences(of: wrong, with: right)
            }
        }

        return preserveBoundaryNewlines
            ? text.trimmingCharacters(in: horizontalTrimChars)
            : text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func replace(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }
}
