import Foundation

/// Converts spoken Persian formatting and punctuation commands into real symbols/newlines,
/// while preserving normal compound nouns such as "نقطه نظر", "نقطه ضعف", and "نقطه شروع".
enum PersianVoiceCommands {
    private static let wbStart = "(?<![\\p{L}\\p{N}_])"
    private static let wbEnd = "(?![\\p{L}\\p{N}_])"

    private static let fillerRegex = try! NSRegularExpression(
        pattern: "\(wbStart)(?:امم+|اِمم+|اومم+|آآآ+)\(wbEnd)"
    )

    private static let phraseRules: [(NSRegularExpression, String)] = [
        ("\(wbStart)نقطه[ \\t]+(?:سر[ \\t]+خط|(?:برو[ \\t]+)?خط[ \\t]+بعدی?)\(wbEnd)", ".\n"),
        ("\(wbStart)پاراگراف[ \\t]+(?:جدید|بعدی)\(wbEnd)", "\n\n"),
        ("\(wbStart)(?:برو[ \\t]+)?(?:خط[ \\t]+جدید|خط[ \\t]+بعدی|خط[ \\t]+بعد|سر[ \\t]+خط)\(wbEnd)", "\n"),
        ("\(wbStart)علامت[ \\t]+(?:سوال|سؤال)\(wbEnd)", "؟"),
        ("\(wbStart)علامت[ \\t]+تعجب\(wbEnd)", "!"),
        ("\(wbStart)نقطه[ \\t]+ویرگول\(wbEnd)", "؛"),
        ("\(wbStart)دو[ \\t]+نقطه\(wbEnd)", ":"),
        ("\(wbStart)کاما[ \\t]+(?:بذار|بگذار)\(wbEnd)", "،"),
        ("\(wbStart)(?:ویرگول|کاما)\(wbEnd)", "،"),
        ("\(wbStart)(?:پرانتز[ \\t]+باز|باز[ \\t]+کردن[ \\t]+پرانتز)\(wbEnd)", "("),
        ("\(wbStart)(?:پرانتز[ \\t]+بسته|بستن[ \\t]+پرانتز)\(wbEnd)", ")"),
        ("\(wbStart)گیومه[ \\t]+باز\(wbEnd)", "«"),
        ("\(wbStart)گیومه[ \\t]+بسته\(wbEnd)", "»")
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    // Standalone "نقطه" -> "." only when NOT followed by common compound-noun continuations.
    private static let standaloneDotRegex = try! NSRegularExpression(
        pattern: "\(wbStart)نقطه\(wbEnd)(?![ \\t]+(?:نظر|ضعف|قوت|شروع|پایان|عطف|مقابل|اتکا|ثقل|مشترک|جوش|انجماد|کور|چین|به))"
    )

    // Clean any model-emitted trailing comma/period right before an explicit punctuation command
    // without erasing an explicit question/exclamation mark placed right before a newline command.
    private static let duplicatePunctRegex = try! NSRegularExpression(
        pattern: "[،؛,]+[ \\t]*([؟!،؛.:])|[.]+[ \\t]*([؟!،؛:])"
    )

    // Remove redundant leading comma/semicolon/period on a new line when previous line already ended with punctuation.
    private static let duplicatePunctAcrossNewlineRegex = try! NSRegularExpression(
        pattern: "([،؛؟!.,:])([ \\t]*\\n)[ \\t]*[،؛.]+[ \\t]*"
    )

    static func apply(_ input: String) -> String {
        guard !input.isEmpty else { return input }
        var text = input
        text = replace(fillerRegex, in: text, with: " ")
        for (regex, replacement) in phraseRules {
            text = replace(regex, in: text, with: replacement)
        }
        text = replace(standaloneDotRegex, in: text, with: ".")
        text = replace(duplicatePunctRegex, in: text, with: "$1$2")
        text = replace(duplicatePunctAcrossNewlineRegex, in: text, with: "$1$2")
        return text
    }

    private static func replace(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }
}
