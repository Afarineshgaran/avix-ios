import XCTest

final class AvixCoreTests: XCTestCase {
    // MARK: - PersianVoiceCommands

    func testVoiceCommandsFormattingAndPunctuation() {
        let raw = "سلام کاما خط بعد خوبی علامت سوال نقطه سر خط پاراگراف جدید تست پرانتز باز یک پرانتز بسته"
        let out = PersianVoiceCommands.apply(raw)
        XCTAssertTrue(out.contains("،"))
        XCTAssertTrue(out.contains("؟"))
        XCTAssertTrue(out.contains(".\n"))
        XCTAssertTrue(out.contains("\n\n"))
        XCTAssertTrue(out.contains("( یک )") || out.contains("(") && out.contains(")"))
    }

    func testVoiceCommandsPreservesCompoundDotWords() {
        let text = "این یک نقطه نظر مهم و نقطه ضعف اصلی است نقطه"
        let out = PersianVoiceCommands.apply(text)
        XCTAssertTrue(out.contains("نقطه نظر"))
        XCTAssertTrue(out.contains("نقطه ضعف"))
        XCTAssertTrue(out.hasSuffix("."))
    }

    func testVoiceCommandsRemovesFillersAndDuplicatePunctuation() {
        let text = "سلام اممم، علامت سوال خط بعد ، خوبی"
        let out = PersianVoiceCommands.apply(text)
        XCTAssertFalse(out.contains("اممم"))
        XCTAssertTrue(out.contains("؟"))
        XCTAssertFalse(out.contains("\n،"))
    }

    // MARK: - PersianTextNormalizer

    func testNormalizerPreservesNewlinesAndAppliesSuffixZWNJ() {
        let input = "من می روم و کتاب ها را بزرگ تر می خوانم و رفته ام\n\nخط دوم"
        let out = PersianTextNormalizer.normalize(input)
        XCTAssertTrue(out.contains("می\u{200C}روم"))
        XCTAssertTrue(out.contains("کتاب\u{200C}ها"))
        XCTAssertTrue(out.contains("بزرگ\u{200C}تر"))
        XCTAssertTrue(out.contains("می\u{200C}خوانم"))
        XCTAssertTrue(out.contains("رفته\u{200C}ام"))
        XCTAssertTrue(out.contains("\n\nخط دوم"))
    }

    func testNormalizerLongestReplacementFirst() {
        let out = PersianTextNormalizer.normalize(
            "اویکس اپ خوب است",
            customReplacements: ["اویکس": "آویکس", "اویکس اپ": "اپ آویکس"]
        )
        XCTAssertEqual(out, "اپ آویکس خوب است")
    }

    // MARK: - KeyboardStateController

    func testKeyboardStateControllerTransitions() {
        let controller = KeyboardStateController(initialLanguage: .persian)
        XCTAssertEqual(controller.state.language, .persian)
        XCTAssertEqual(controller.state.panel, .letters)

        let toggled = controller.toggleLanguage()
        XCTAssertEqual(toggled, .english)
        XCTAssertEqual(controller.state.language, .english)

        controller.onShiftTapped(nowMs: 1000)
        XCTAssertEqual(controller.state.shiftState, .once)
        controller.onShiftTapped(nowMs: 1200)
        XCTAssertEqual(controller.state.shiftState, .locked)
        controller.onShiftTapped(nowMs: 1500)
        XCTAssertEqual(controller.state.shiftState, .off)

        controller.onInputStarted(hint: .numeric, savedLanguage: .persian)
        XCTAssertEqual(controller.state.panel, .numbers)

        controller.onInputStarted(hint: .emailOrURL, savedLanguage: .persian)
        XCTAssertEqual(controller.state.language, .english)
        XCTAssertEqual(controller.state.panel, .letters)

        controller.toggleSymbols()
        XCTAssertEqual(controller.state.panel, .symbols1)
        controller.toggleSymbolsPage()
        XCTAssertEqual(controller.state.panel, .symbols2)
    }

    // MARK: - WordSuggestionEngine & AvixLearnedMemory

    func testSuggestionFixesAndTypoCorrection() {
        let engine = WordSuggestionEngine(
            faWords: ["سلام", "خوبی", "کتاب", "برنامه"],
            enWords: ["hello", "world", "please", "keyboard"]
        )
        let faFix = engine.suggest(rawWord: "میکنم", language: .persian)
        XCTAssertEqual(faFix.autoCorrectTarget, "می‌کنم")

        let enTypo = engine.suggest(rawWord: "hllo", language: .english)
        XCTAssertEqual(enTypo.autoCorrectTarget, "hello")

        let enContraction = engine.suggest(rawWord: "dont", language: .english)
        XCTAssertEqual(enContraction.autoCorrectTarget, "don't")
    }

    func testThreeLayerNextWordPredictionAndLearning() {
        let engine = WordSuggestionEngine(
            faWords: ["سلام", "من", "محسن", "رسولی", "و", "عرض", "ادب"],
            enWords: [],
            nextWordSeeds: ["سلام": ["خوبی", "دوست"]]
        )
        var mem = AvixLearnedMemory()
        mem.recordMultiWord(phrase: "سلام و عرض ادب")
        mem.recordMultiWord(phrase: "سلام من محسن رسولی")

        let fromSalam = engine.suggestNextWord(
            prevPrevWord: nil,
            previousWord: "سلام",
            language: .persian,
            learnedBigrams: mem.bigrams,
            learnedTrigrams: mem.trigrams
        )
        XCTAssertTrue(fromSalam.contains("و") || fromSalam.contains("من"))

        let fromTri = engine.suggestNextWord(
            prevPrevWord: "سلام",
            previousWord: "من",
            language: .persian,
            learnedBigrams: mem.bigrams,
            learnedTrigrams: mem.trigrams
        )
        XCTAssertEqual(fromTri.first, "محسن")
    }
}
