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

    var switchLabel: String {
        switch self {
        case .persian: return "EN"
        case .english: return "فا"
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

enum ReturnKeyStyle: Equatable {
    case `default`
    case search
    case send
    case go
    case next
    case done

    var isAccentBlue: Bool {
        switch self {
        case .search, .send, .go, .done:
            return true
        case .default, .next:
            return false
        }
    }

    func title(for language: KeyboardLanguage) -> String? {
        switch (self, language) {
        case (.default, _): return nil
        case (.search, .persian): return "جستجو"
        case (.search, .english): return "Search"
        case (.send, .persian): return "ارسال"
        case (.send, .english): return "Send"
        case (.go, .persian): return "برو"
        case (.go, .english): return "Go"
        case (.next, .persian): return "بعدی"
        case (.next, .english): return "Next"
        case (.done, .persian): return "تأیید"
        case (.done, .english): return "Done"
        }
    }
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
    let altTexts: [String]
    let hint: String?
    let isolateLtr: Bool
    let iconType: KeyIcon?

    var altText: String? { altTexts.first }

    init(
        label: String,
        action: KeyAction,
        weight: Double = 1.0,
        isAltStyle: Bool = false,
        altText: String? = nil,
        altTexts: [String]? = nil,
        hint: String? = nil,
        isolateLtr: Bool = false,
        iconType: KeyIcon? = nil
    ) {
        self.label = label
        self.action = action
        self.weight = weight
        self.isAltStyle = isAltStyle
        if let altTexts {
            self.altTexts = altTexts
        } else if let altText, !altText.isEmpty {
            self.altTexts = [altText]
        } else {
            self.altTexts = []
        }
        self.hint = hint
        self.isolateLtr = isolateLtr
        self.iconType = iconType
    }
}

/// Native-iOS/Samsung-inspired bilingual keyboard layout definitions:
/// - Persian standard mobile layout with permanent Persian number row
/// - English QWERTY layout with permanent Latin number row
/// - Symbols pages 1/2 and dedicated numeric pad
/// - Multi-option long-press alternates for common Persian & punctuation keys
enum KeyboardLayouts {
    private static let persianDigits = ["۱", "۲", "۳", "۴", "۵", "۶", "۷", "۸", "۹", "۰"]
    private static let latinDigits = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]

    private static func textKey(
        _ label: String,
        value: String? = nil,
        weight: Double = 1.0,
        isAltStyle: Bool = false,
        altText: String? = nil,
        altTexts: [String]? = nil,
        hint: String? = nil,
        isolateLtr: Bool = false
    ) -> KeySpec {
        let resolvedAlts: [String]
        if let altTexts {
            resolvedAlts = altTexts
        } else if let altText, !altText.isEmpty {
            resolvedAlts = [altText]
        } else {
            resolvedAlts = []
        }
        return KeySpec(
            label: label,
            action: .text(value ?? label),
            weight: weight,
            isAltStyle: isAltStyle,
            altTexts: resolvedAlts,
            hint: hint ?? resolvedAlts.first,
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

    private static func languageKey(language: KeyboardLanguage, weight: Double, showLanguageLabel: Bool) -> KeySpec {
        if showLanguageLabel {
            return KeySpec(label: language.switchLabel, action: .switchLanguage, weight: weight, isAltStyle: true, iconType: nil)
        }
        return KeySpec(label: "", action: .switchLanguage, weight: weight, isAltStyle: true, iconType: .globe)
    }

    private static func enterKey(weight: Double) -> KeySpec {
        KeySpec(label: "", action: .enter, weight: weight, isAltStyle: true, iconType: .enter)
    }

    private static func spacer(weight: Double) -> KeySpec {
        KeySpec(label: "", action: .spacer, weight: weight)
    }

    static func rows(for state: KeyboardUiState, showLanguageLabel: Bool = true) -> [[KeySpec]] {
        switch state.panel {
        case .letters:
            switch state.language {
            case .persian: return persianRows(shiftState: state.shiftState, showLanguageLabel: showLanguageLabel)
            case .english: return englishRows(shiftState: state.shiftState, showLanguageLabel: showLanguageLabel)
            }
        case .symbols1:
            return symbols1Rows(language: state.language, showLanguageLabel: showLanguageLabel)
        case .symbols2:
            return symbols2Rows(language: state.language, showLanguageLabel: showLanguageLabel)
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

    private static func persianBottomRow(showLanguageLabel: Bool) -> [KeySpec] {
        [
            KeySpec(label: "۱۲۳", action: .toggleSymbols, weight: 1.35, isAltStyle: true),
            languageKey(language: .persian, weight: 1.05, showLanguageLabel: showLanguageLabel),
            textKey("،", weight: 0.9, altTexts: ["؛", ":"], hint: "؛"),
            KeySpec(label: KeyboardLanguage.persian.spaceLabel, action: .space, weight: 3.2),
            KeySpec(label: "نیم‌", action: .zwnj, weight: 1.0, isAltStyle: true),
            textKey(".", weight: 0.9, altTexts: ["؟", "!", "،", "؛"], hint: "؟"),
            enterKey(weight: 1.5)
        ]
    }

    private static func englishBottomRow(
        language: KeyboardLanguage,
        showLanguageLabel: Bool,
        symbolsLabel: String = "!#1",
        spaceLabel: String? = nil,
        comma: String = ",",
        commaAlts: [String] = [";", ":"],
        dotAlts: [String] = ["?", "!", ",", ";"]
    ) -> [KeySpec] {
        [
            KeySpec(label: symbolsLabel, action: .toggleSymbols, weight: 1.35, isAltStyle: true),
            languageKey(language: language, weight: 1.05, showLanguageLabel: showLanguageLabel),
            textKey(comma, weight: 0.95, altTexts: commaAlts, hint: commaAlts.first),
            KeySpec(label: spaceLabel ?? language.spaceLabel, action: .space, weight: 4.0),
            textKey(".", weight: 0.95, altTexts: dotAlts, hint: dotAlts.first),
            enterKey(weight: 1.7)
        ]
    }

    private static func persianRows(shiftState: ShiftState, showLanguageLabel: Bool) -> [[KeySpec]] {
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
                persianBottomRow(showLanguageLabel: showLanguageLabel)
            ]
        }

        return [
            persianNumberRow(useLatin: false),
            [
                textKey("ض"), textKey("ص"), textKey("ث"), textKey("ق"),
                textKey("ف"), textKey("غ"), textKey("ع", altTexts: ["أ"]),
                textKey("ه", altTexts: ["ة", "ۀ"]), textKey("خ"), textKey("ح"),
                textKey("ج"), textKey("چ")
            ],
            [
                textKey("ش"), textKey("س"), textKey("ی", altTexts: ["ئ", "ي"]),
                textKey("ب"), textKey("ل"), textKey("ا", altTexts: ["آ", "أ", "إ"]),
                textKey("ت"), textKey("ن"), textKey("م"),
                textKey("ک", altTexts: ["ء", "ك"]), textKey("گ")
            ],
            [
                shiftKey(shiftState, weight: 1.35),
                textKey("ظ"), textKey("ط"), textKey("ز"), textKey("ر"),
                textKey("ذ"), textKey("د"), textKey("پ"),
                textKey("و", altTexts: ["ؤ"]), textKey("ژ"),
                backspaceKey(weight: 1.35)
            ],
            persianBottomRow(showLanguageLabel: showLanguageLabel)
        ]
    }

    private static func englishRows(shiftState: ShiftState, showLanguageLabel: Bool) -> [[KeySpec]] {
        let upper = shiftState != .off
        func letter(_ ch: String, _ alts: [String] = []) -> KeySpec {
            let shown = upper ? ch.uppercased() : ch
            return textKey(shown, value: shown, altTexts: alts, hint: alts.first)
        }

        return [
            latinNumberRow(usePersianAlt: true),
            [
                letter("q", ["!"]), letter("w", ["@"]), letter("e", ["#", "é", "è"]), letter("r", ["$"]),
                letter("t", ["%"]), letter("y", ["^"]), letter("u", ["&", "ü"]), letter("i", ["*"]),
                letter("o", ["(", "ö"]), letter("p", [")"])
            ],
            [
                spacer(weight: 0.45),
                letter("a", ["-", "á", "à"]), letter("s", ["_"]), letter("d", ["+"]), letter("f", ["="]),
                letter("g", ["/"]), letter("h", [";"]), letter("j", [":"]), letter("k", ["\""]),
                letter("l", ["'"]),
                spacer(weight: 0.45)
            ],
            [
                shiftKey(shiftState, weight: 1.45),
                letter("z"), letter("x"), letter("c", ["ç"]), letter("v"),
                letter("b"), letter("n", ["ñ"]), letter("m", ["?"]),
                backspaceKey(weight: 1.45)
            ],
            englishBottomRow(language: .english, showLanguageLabel: showLanguageLabel)
        ]
    }

    private static func symbols1Rows(language: KeyboardLanguage, showLanguageLabel: Bool) -> [[KeySpec]] {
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
            ? englishBottomRow(language: language, showLanguageLabel: showLanguageLabel, symbolsLabel: backLabel, comma: "،", commaAlts: ["؛", ":"], dotAlts: ["؟", "!", "،", "؛"])
            : englishBottomRow(language: language, showLanguageLabel: showLanguageLabel, symbolsLabel: backLabel)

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

    private static func symbols2Rows(language: KeyboardLanguage, showLanguageLabel: Bool) -> [[KeySpec]] {
        let isFa = language == .persian
        let backLabel = isFa ? "ابج" : "ABC"
        let numberRow = isFa ? persianNumberRow(useLatin: true) : latinNumberRow(usePersianAlt: false)
        let bottom = isFa
            ? englishBottomRow(language: language, showLanguageLabel: showLanguageLabel, symbolsLabel: backLabel, comma: "،", commaAlts: ["؛", ":"], dotAlts: ["؟", "!", "،", "؛"])
            : englishBottomRow(language: language, showLanguageLabel: showLanguageLabel, symbolsLabel: backLabel)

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
