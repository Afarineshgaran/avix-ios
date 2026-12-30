import Foundation

enum KeyboardLanguage: String {
    case persian = "fa"
    case english = "en"

    var spaceLabel: String {
        switch self {
        case .persian: return "فارسی"
        case .english: return "English"
        }
    }

    static func fromCode(_ code: String?) -> KeyboardLanguage {
        code == "en" ? .english : .persian
    }
}

enum ShiftState: Equatable {
    case off
    case once
    case locked
}

enum KeyboardPanel: Equatable {
    case letters
    case symbols1
    case symbols2
    case numbers
    case voice
}

enum KeyIcon: Equatable {
    case shiftOff
    case shiftOn
    case shiftLocked
    case backspace
    case globe
    case enter
}

enum KeyAction: Equatable {
    case text(String)
    case shift
    case backspace
    case space
    case zwnj
    case enter
    case switchLanguage
    case toggleSymbols
    case toggleSymbolsPage
    case backToLetters
    case spacer
}

struct KeySpec: Equatable {
    let label: String
    let action: KeyAction
    let weight: Double
    let isAltStyle: Bool
    let altText: String?
    let hint: String?
    let isolateLtr: Bool
    let iconType: KeyIcon?

    init(
        label: String,
        action: KeyAction,
        weight: Double = 1.0,
        isAltStyle: Bool = false,
        altText: String? = nil,
        hint: String? = nil,
        isolateLtr: Bool = false,
        iconType: KeyIcon? = nil
    ) {
        self.label = label
        self.action = action
        self.weight = weight
        self.isAltStyle = isAltStyle
        self.altText = altText
        self.hint = hint
        self.isolateLtr = isolateLtr
        self.iconType = iconType
    }
}

/// Samsung-inspired bilingual keyboard layout definitions:
/// - Persian standard mobile layout with permanent Persian number row
/// - English QWERTY layout with permanent Latin number row
/// - Symbols pages 1/2 and dedicated numeric pad
/// - Subtle long-press alt characters on common keys
enum KeyboardLayouts {
    private static let persianDigits = ["۱", "۲", "۳", "۴", "۵", "۶", "۷", "۸", "۹", "۰"]
    private static let latinDigits = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]

    private static func textKey(
        _ label: String,
        value: String? = nil,
        weight: Double = 1.0,
        isAltStyle: Bool = false,
        altText: String? = nil,
        hint: String? = nil,
        isolateLtr: Bool = false
    ) -> KeySpec {
        KeySpec(
            label: label,
            action: .text(value ?? label),
            weight: weight,
            isAltStyle: isAltStyle,
            altText: altText,
            hint: hint ?? altText,
            isolateLtr: isolateLtr
        )
    }

    private static func digitKey(_ label: String, alt: String?) -> KeySpec {
        KeySpec(label: label, action: .text(label), weight: 1.0, altText: alt, hint: nil)
    }

    private static func shiftKey(_ state: ShiftState, weight: Double) -> KeySpec {
        let icon: KeyIcon = switch state {
        case .off: .shiftOff
        case .once: .shiftOn
        case .locked: .shiftLocked
        }
        return KeySpec(label: "", action: .shift, weight: weight, isAltStyle: true, iconType: icon)
    }

    private static func backspaceKey(weight: Double) -> KeySpec {
        KeySpec(label: "", action: .backspace, weight: weight, isAltStyle: true, iconType: .backspace)
    }

    private static func globeKey(weight: Double) -> KeySpec {
        KeySpec(label: "", action: .switchLanguage, weight: weight, isAltStyle: true, iconType: .globe)
    }

    private static func enterKey(weight: Double) -> KeySpec {
        KeySpec(label: "", action: .enter, weight: weight, isAltStyle: true, iconType: .enter)
    }

    private static func spacer(weight: Double) -> KeySpec {
        KeySpec(label: "", action: .spacer, weight: weight)
    }

    static func rows(for state: KeyboardUiState) -> [[KeySpec]] {
        switch state.panel {
        case .letters:
            switch state.language {
            case .persian: return persianRows(shiftState: state.shiftState)
            case .english: return englishRows(shiftState: state.shiftState)
            }
        case .symbols1:
            return symbols1Rows(language: state.language)
        case .symbols2:
            return symbols2Rows(language: state.language)
        case .numbers:
            return numberPadRows(language: state.language)
        case .voice:
            return []
        }
    }

    private static func persianNumberRow(useLatin: Bool = false) -> [KeySpec] {
        if useLatin {
            return latinDigits.enumerated().map { digitKey($1, alt: persianDigits[$0]) }
        }
        return persianDigits.enumerated().map { digitKey($1, alt: latinDigits[$0]) }
    }

    private static func latinNumberRow(usePersianAlt: Bool = true) -> [KeySpec] {
        latinDigits.enumerated().map { digitKey($1, alt: usePersianAlt ? persianDigits[$0] : nil) }
    }

    private static func persianBottomRow() -> [KeySpec] {
        [
            KeySpec(label: "۱۲۳", action: .toggleSymbols, weight: 1.35, isAltStyle: true),
            globeKey(weight: 1.05),
            textKey("،", weight: 0.9, altText: "؛"),
            KeySpec(label: KeyboardLanguage.persian.spaceLabel, action: .space, weight: 3.2),
            KeySpec(label: "نیم‌", action: .zwnj, weight: 1.0, isAltStyle: true),
            textKey(".", weight: 0.9, altText: "؟"),
            enterKey(weight: 1.5)
        ]
    }

    private static func englishBottomRow(
        symbolsLabel: String = "!#1",
        spaceLabel: String = KeyboardLanguage.english.spaceLabel,
        comma: String = ",",
        commaAlt: String = ";",
        dotAlt: String = "?"
    ) -> [KeySpec] {
        [
            KeySpec(label: symbolsLabel, action: .toggleSymbols, weight: 1.35, isAltStyle: true),
            globeKey(weight: 1.05),
            textKey(comma, weight: 0.95, altText: commaAlt),
            KeySpec(label: spaceLabel, action: .space, weight: 4.0),
            textKey(".", weight: 0.95, altText: dotAlt),
            enterKey(weight: 1.7)
        ]
    }

    private static func persianRows(shiftState: ShiftState) -> [[KeySpec]] {
        if shiftState != .off {
            return [
                persianNumberRow(useLatin: true),
                [
                    textKey("ً"), textKey("ٌ"), textKey("ٍ"), textKey("َ"),
                    textKey("ُ"), textKey("ِ"), textKey("ّ"), textKey("ْ"),
                    textKey("»", value: "«", isolateLtr: true),
                    textKey("«", value: "»", isolateLtr: true),
                    textKey("؛"), textKey("؟")
                ],
                [
                    textKey("آ"), textKey("أ"), textKey("إ"), textKey("ء"),
                    textKey("ئ"), textKey("ؤ"), textKey("ة"), textKey("ـ"),
                    textKey("/"), textKey(":"), textKey("!")
                ],
                [
                    shiftKey(shiftState, weight: 1.35),
                    textKey(")", value: "(", isolateLtr: true),
                    textKey("(", value: ")", isolateLtr: true),
                    textKey("]", value: "[", isolateLtr: true),
                    textKey("[", value: "]", isolateLtr: true),
                    textKey("}", value: "{", isolateLtr: true),
                    textKey("{", value: "}", isolateLtr: true),
                    textKey("-"), textKey("_"), textKey("+"),
                    backspaceKey(weight: 1.35)
                ],
                persianBottomRow()
            ]
        }

        return [
            persianNumberRow(useLatin: false),
            [
                textKey("ض"), textKey("ص"), textKey("ث"), textKey("ق"),
                textKey("ف"), textKey("غ"), textKey("ع", altText: "أ"),
                textKey("ه", altText: "ة"), textKey("خ"), textKey("ح"),
                textKey("ج"), textKey("چ")
            ],
            [
                textKey("ش"), textKey("س"), textKey("ی", altText: "ئ"),
                textKey("ب"), textKey("ل"), textKey("ا", altText: "آ"),
                textKey("ت"), textKey("ن"), textKey("م"),
                textKey("ک", altText: "ء"), textKey("گ")
            ],
            [
                shiftKey(shiftState, weight: 1.35),
                textKey("ظ"), textKey("ط"), textKey("ز"), textKey("ر"),
                textKey("ذ"), textKey("د"), textKey("پ"),
                textKey("و", altText: "ؤ"), textKey("ژ"),
                backspaceKey(weight: 1.35)
            ],
            persianBottomRow()
        ]
    }

    private static func englishRows(shiftState: ShiftState) -> [[KeySpec]] {
        let upper = shiftState != .off
        func letter(_ ch: String, _ alt: String? = nil) -> KeySpec {
            let shown = upper ? ch.uppercased() : ch
            return textKey(shown, value: shown, altText: alt, hint: alt)
        }

        return [
            latinNumberRow(usePersianAlt: true),
            [
                letter("q", "!"), letter("w", "@"), letter("e", "#"), letter("r", "$"),
                letter("t", "%"), letter("y", "^"), letter("u", "&"), letter("i", "*"),
                letter("o", "("), letter("p", ")")
            ],
            [
                spacer(weight: 0.45),
                letter("a", "-"), letter("s", "_"), letter("d", "+"), letter("f", "="),
                letter("g", "/"), letter("h", ";"), letter("j", ":"), letter("k", "\""),
                letter("l", "'"),
                spacer(weight: 0.45)
            ],
            [
                shiftKey(shiftState, weight: 1.45),
                letter("z"), letter("x"), letter("c"), letter("v"),
                letter("b"), letter("n"), letter("m", "?"),
                backspaceKey(weight: 1.45)
            ],
            englishBottomRow()
        ]
    }

    private static func symbols1Rows(language: KeyboardLanguage) -> [[KeySpec]] {
        let isFa = language == .persian
        let backLabel = isFa ? "ابج" : "ABC"
        let numberRow = isFa ? persianNumberRow(useLatin: false) : latinNumberRow(usePersianAlt: true)
        let row2: [KeySpec] = isFa ? [
            textKey("*"), textKey("\""), textKey("'"), textKey(":"),
            textKey("؛"), textKey("!"), textKey("؟"), textKey("،"),
            textKey("»", value: "«", isolateLtr: true),
            textKey("«", value: "»", isolateLtr: true)
        ] : [
            textKey("*"), textKey("\""), textKey("'"), textKey(":"),
            textKey(";"), textKey("!"), textKey("?"), textKey("_"),
            textKey("="), textKey("\\")
        ]
        let row3: [KeySpec] = [
            KeySpec(label: "1/2", action: .toggleSymbolsPage, weight: 1.45, isAltStyle: true),
            textKey("~"), textKey("`"), textKey("|"), textKey("•"),
            textKey("<"), textKey(">"), textKey("["), textKey("]"),
            backspaceKey(weight: 1.45)
        ]
        let bottom = isFa
            ? englishBottomRow(symbolsLabel: backLabel, spaceLabel: language.spaceLabel, comma: "،", commaAlt: "؛", dotAlt: "؟")
            : englishBottomRow(symbolsLabel: backLabel, spaceLabel: language.spaceLabel)

        return [
            numberRow,
            [
                textKey("@"), textKey("#"), textKey("$"), textKey("%"),
                textKey("&"), textKey("-"), textKey("+"), textKey("("),
                textKey(")"), textKey("/")
            ],
            row2,
            row3,
            bottom
        ]
    }

    private static func symbols2Rows(language: KeyboardLanguage) -> [[KeySpec]] {
        let isFa = language == .persian
        let backLabel = isFa ? "ابج" : "ABC"
        let numberRow = isFa ? persianNumberRow(useLatin: true) : latinNumberRow(usePersianAlt: false)
        let bottom = isFa
            ? englishBottomRow(symbolsLabel: backLabel, spaceLabel: language.spaceLabel, comma: "،", commaAlt: "؛", dotAlt: "؟")
            : englishBottomRow(symbolsLabel: backLabel, spaceLabel: language.spaceLabel)

        return [
            numberRow,
            [
                textKey("°"), textKey("^"), textKey("£"), textKey("€"),
                textKey("¥"), textKey("¢"), textKey("÷"), textKey("×"),
                textKey("√"), textKey("π")
            ],
            [
                textKey("{"), textKey("}"), textKey("\\"), textKey("["),
                textKey("]"), textKey("©"), textKey("®"), textKey("™"),
                textKey("§"), textKey("¶")
            ],
            [
                KeySpec(label: "2/2", action: .toggleSymbolsPage, weight: 1.45, isAltStyle: true),
                textKey("∆"), textKey("Ω"), textKey("μ"), textKey("≠"),
                textKey("≈"), textKey("≤"), textKey("≥"), textKey("±"),
                backspaceKey(weight: 1.45)
            ],
            bottom
        ]
    }

    private static func numberPadRows(language: KeyboardLanguage) -> [[KeySpec]] {
        let backLabel = language == .persian ? "ابج" : "ABC"
        return [
            [textKey("1"), textKey("2"), textKey("3"), textKey("-", isAltStyle: true, altText: "_")],
            [textKey("4"), textKey("5"), textKey("6"), textKey("+", isAltStyle: true, altText: "=")],
            [textKey("7"), textKey("8"), textKey("9"), backspaceKey(weight: 1.0)],
            [
                KeySpec(label: backLabel, action: .backToLetters, weight: 1.0, isAltStyle: true),
                textKey("0", altText: "+"),
                textKey(".", altText: ","),
                enterKey(weight: 1.0)
            ]
        ]
    }
}
