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

    // MARK: - Native iOS UX Helpers & Multi-Option Alternates

    func testAutoCapitalizationRules() {
        XCTAssertTrue(KeyboardStateController.shouldAutoCapitalize(beforeCursor: "", language: .english))
        XCTAssertTrue(KeyboardStateController.shouldAutoCapitalize(beforeCursor: "Hello. ", language: .english))
        XCTAssertTrue(KeyboardStateController.shouldAutoCapitalize(beforeCursor: "Wait! ", language: .english))
        XCTAssertTrue(KeyboardStateController.shouldAutoCapitalize(beforeCursor: "Line1\n", language: .english))
        XCTAssertFalse(KeyboardStateController.shouldAutoCapitalize(beforeCursor: "Hello ", language: .english))
        XCTAssertFalse(KeyboardStateController.shouldAutoCapitalize(beforeCursor: "", language: .persian))

        let ctrl = KeyboardStateController(initialLanguage: .english)
        ctrl.setShiftOnceIfAutoCap()
        XCTAssertEqual(ctrl.state.shiftState, .once)
    }

    func testDoubleSpacePeriodRules() {
        XCTAssertTrue(KeyboardStateController.shouldInsertDoubleSpacePeriod(beforeCursor: "Hello ", timeDeltaMs: 250, enabled: true))
        XCTAssertFalse(KeyboardStateController.shouldInsertDoubleSpacePeriod(beforeCursor: "Hello ", timeDeltaMs: 600, enabled: true))
        XCTAssertFalse(KeyboardStateController.shouldInsertDoubleSpacePeriod(beforeCursor: "Hello. ", timeDeltaMs: 200, enabled: true))
        XCTAssertFalse(KeyboardStateController.shouldInsertDoubleSpacePeriod(beforeCursor: "  ", timeDeltaMs: 200, enabled: true))
        XCTAssertFalse(KeyboardStateController.shouldInsertDoubleSpacePeriod(beforeCursor: "Hello ", timeDeltaMs: 200, enabled: false))
    }

    func testLayoutsMultiOptionAltsAndLanguageLabel() {
        let faRows = KeyboardLayouts.rows(for: KeyboardUiState(language: .persian, panel: .letters), showLanguageLabel: true)
        let alef = faRows.flatMap { $0 }.first { $0.label == "ا" }
        XCTAssertEqual(alef?.altTexts, ["آ", "أ", "إ"])

        let faSwitch = faRows.flatMap { $0 }.first { $0.action == .switchLanguage }
        XCTAssertEqual(faSwitch?.label, "EN")
        XCTAssertNil(faSwitch?.iconType)

        let enRows = KeyboardLayouts.rows(for: KeyboardUiState(language: .english, panel: .letters), showLanguageLabel: true)
        let enSwitch = enRows.flatMap { $0 }.first { $0.action == .switchLanguage }
        XCTAssertEqual(enSwitch?.label, "فا")

        let faGlobeRows = KeyboardLayouts.rows(for: KeyboardUiState(language: .persian, panel: .letters), showLanguageLabel: false)
        let globe = faGlobeRows.flatMap { $0 }.first { $0.action == .switchLanguage }
        XCTAssertEqual(globe?.iconType, .globe)
    }

    // MARK: - KeyboardLayoutGeometry

    func testGeometryZeroDeadZonesAndNumberRowWeight() {
        let state = KeyboardUiState(language: .persian, panel: .letters)
        let rows = KeyboardLayouts.rows(for: state)
        let geo = KeyboardLayoutGeometry.compute(
            rows: rows,
            width: 390,
            height: 226,
            isNumberPad: false,
            gapHStandard: 5.5,
            gapHDense: 3.5,
            gapV: 9.0,
            gapVNumberRow: 7.0
        )
        XCTAssertFalse(geo.keys.isEmpty)

        // Number row should be shorter than standard letter row (0.76 weight)
        let numKey = geo.keys.first { $0.isNumberRow }!
        let letterKey = geo.keys.first { $0.rowIndex == 1 }!
        XCTAssertLessThan(numKey.visualRect.height, letterKey.visualRect.height)

        // Dense row (>= 11 keys) uses dense horizontal gap
        let row1Keys = geo.keys.filter { $0.rowIndex == 1 }
        XCTAssertGreaterThanOrEqual(row1Keys.count, 11)
        let hGap = row1Keys[1].visualRect.left - row1Keys[0].visualRect.right
        XCTAssertEqual(hGap, 3.5, accuracy: 0.01)

        // Zero dead zones on dense grid sample across entire surface
        for y in stride(from: 0.0, through: 226.0, by: 10.0) {
            for x in stride(from: 0.0, through: 390.0, by: 10.0) {
                XCTAssertNotNil(geo.findKey(atX: x, y: y), "Dead zone at (\(x), \(y))")
            }
        }

        // Midpoint between two adjacent keys resolves unambiguously
        let midX = (row1Keys[0].visualRect.right + row1Keys[1].visualRect.left) * 0.5
        let midY = row1Keys[0].visualRect.centerY
        XCTAssertEqual(geo.findKey(atX: midX - 0.1, y: midY)?.colIndex, row1Keys[0].colIndex)
        XCTAssertEqual(geo.findKey(atX: midX + 0.1, y: midY)?.colIndex, row1Keys[1].colIndex)

        // Outer margins fall back cleanly to nearest edge key
        XCTAssertEqual(geo.findKey(atX: -5, y: midY)?.colIndex, row1Keys.first?.colIndex)
        XCTAssertEqual(geo.findKey(atX: 400, y: midY)?.colIndex, row1Keys.last?.colIndex)
    }

    func testGeometrySkipsSpacersOnEnglishMiddleRow() {
        let state = KeyboardUiState(language: .english, panel: .letters)
        let rows = KeyboardLayouts.rows(for: state)
        let geo = KeyboardLayoutGeometry.compute(
            rows: rows,
            width: 390,
            height: 226,
            isNumberPad: false,
            gapHStandard: 5.5,
            gapHDense: 3.5,
            gapV: 9.0,
            gapVNumberRow: 7.0
        )
        XCTAssertFalse(geo.keys.contains { $0.spec.action == .spacer })
        let row2 = geo.keys.filter { $0.rowIndex == 2 }
        XCTAssertEqual(row2.count, 9) // a..l
        XCTAssertGreaterThan(row2.first!.visualRect.left, 5.0)
        XCTAssertEqual(row2.first!.touchRect.left, 0.0, accuracy: 0.001)
        XCTAssertEqual(row2.last!.touchRect.right, 390.0, accuracy: 0.001)
    }
}
