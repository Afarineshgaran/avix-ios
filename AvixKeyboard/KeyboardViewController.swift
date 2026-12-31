import UIKit

/// Lightweight native-iOS/Samsung-style bilingual Keyboard Extension for Avix (آویکس).
/// IMPORTANT: Never load TinyASR inside this extension (iOS Jetsam cap is ~30-60 MB).
/// Audio capture and offline Persian ASR run inside AvixApp via App Groups.
final class KeyboardViewController: UIInputViewController {
    private let stateController = KeyboardStateController(initialLanguage: KeyboardLanguage.fromCode(SharedConstants.keyboardLanguage))
    private let haptics = HapticFeedbackController()
    private let canvasView = KeyboardCanvasView()
    private let previewOverlay = KeyPreviewOverlayView()
    private lazy var suggestionEngine: WordSuggestionEngine = .fromBundle(.main)

    private let suggestionQueue = DispatchQueue(label: "app.ohid.avix.suggestions", qos: .userInitiated)
    private var suggestionGen: UInt64 = 0

    private let lmDB = PersonalLmDatabase.shared
    private var learnedMemory = AvixLearnedMemory()
    private var lastAutoCorrection: (original: String, corrected: String, trailing: String)?
    private var lastUndoInsertion: String?
    private var heightConstraint: NSLayoutConstraint?

    // Cursor cache with 180ms local-edit echo guard so async textDocumentProxy lag never flashes stale text.
    private var cachedBeforeCursor: String = ""
    private var lastLocalEditTime: TimeInterval = 0
    private let echoGuardSeconds: TimeInterval = 0.18
    private var lastSpaceTapMs: Int64 = 0

    private let rootStack = UIStackView()
    private let toolbarStack = UIStackView()
    private let suggestionStack = UIStackView()
    private let pasteChipButton = UIButton(type: .system)
    private let undoButton = UIButton(type: .system)
    private let helpButton = UIButton(type: .system)
    private let micButton = UIButton(type: .system)
    private let helpPanel = UIView()
    private var isShowingHelp = false

    private var backspaceDelayWork: DispatchWorkItem?
    private var backspaceRepeatTimer: Timer?
    private var backspaceRepeatCount = 0
    private var isWordDeleting = false

    private let standardKeyboardHeight: CGFloat = 276
    private let numberPadHeight: CGFloat = 232

    override func viewDidLoad() {
        super.viewDidLoad()
        learnedMemory = lmDB.snapshotMemory()
        setupRootUI()
        wireCanvasCallbacks()
        updateBackgroundColor()
        syncBeforeCursorFromProxy()
        applyInputHintFromProxy()
        applyAutoCapitalizationIfNeeded()
        pushStateToCanvas()
        scheduleSuggestionRefresh()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        learnedMemory = lmDB.snapshotMemory()
        haptics.prepare()
        updateBackgroundColor()
        syncBeforeCursorFromProxy()
        applyInputHintFromProxy()
        handleAutoInsertIfNeeded()
        applyAutoCapitalizationIfNeeded()
        pushStateToCanvas()
        scheduleSuggestionRefresh()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        lmDB.flush()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        let now = Date().timeIntervalSince1970
        if now - lastLocalEditTime >= echoGuardSeconds {
            syncBeforeCursorFromProxy()
        }
        applyAutoCapitalizationIfNeeded()
        pushStateToCanvas()
        scheduleSuggestionRefresh()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            updateBackgroundColor()
            canvasView.setNeedsDisplay()
            previewOverlay.setNeedsDisplay()
        }
    }

    // MARK: - UI Setup

    private func setupRootUI() {
        let hc = view.heightAnchor.constraint(equalToConstant: standardKeyboardHeight)
        hc.priority = .init(999)
        hc.isActive = true
        heightConstraint = hc

        rootStack.axis = .vertical
        rootStack.spacing = 6
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(rootStack)
        NSLayoutConstraint.activate([
            rootStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 3),
            rootStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -3),
            rootStack.topAnchor.constraint(equalTo: view.topAnchor, constant: 5),
            rootStack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -5)
        ])

        setupToolbar()
        setupHelpPanel()

        canvasView.previewOverlay = previewOverlay

        rootStack.addArrangedSubview(toolbarStack)
        rootStack.addArrangedSubview(canvasView)
        rootStack.addArrangedSubview(helpPanel)

        previewOverlay.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(previewOverlay)
        NSLayoutConstraint.activate([
            previewOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            previewOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            previewOverlay.topAnchor.constraint(equalTo: view.topAnchor),
            previewOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    private func updateBackgroundColor() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        view.backgroundColor = isDark
            ? UIColor(red: 0x1C/255, green: 0x1C/255, blue: 0x1E/255, alpha: 1)
            : UIColor(red: 0xD1/255, green: 0xD3/255, blue: 0xD9/255, alpha: 1)
    }

    private func setupToolbar() {
        toolbarStack.axis = .horizontal
        toolbarStack.spacing = 4
        toolbarStack.alignment = .center
        toolbarStack.semanticContentAttribute = .forceLeftToRight
        toolbarStack.heightAnchor.constraint(equalToConstant: 36).isActive = true

        let gearButton = makeToolbarIconButton(systemImage: "gearshape", label: "تنظیمات", action: #selector(handleGearTap))
        helpButton.configuration = iconButtonConfig(systemImage: "questionmark.circle", tint: .secondaryLabel)
        helpButton.accessibilityLabel = "راهنما"
        helpButton.addTarget(self, action: #selector(handleHelpTap), for: .touchUpInside)

        undoButton.configuration = iconButtonConfig(systemImage: "arrow.uturn.backward", tint: .secondaryLabel)
        undoButton.accessibilityLabel = "بازگشت"
        undoButton.isEnabled = false
        undoButton.addTarget(self, action: #selector(handleUndoTap), for: .touchUpInside)

        var micConfig = UIButton.Configuration.filled()
        micConfig.image = UIImage(systemName: "mic.fill")
        micConfig.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        micConfig.cornerStyle = .capsule
        micConfig.baseBackgroundColor = .systemBlue
        micButton.configuration = micConfig
        micButton.accessibilityLabel = "شروع ضبط فارسی"
        micButton.addTarget(self, action: #selector(handleMicTap), for: .touchUpInside)

        var pasteCfg = UIButton.Configuration.tinted()
        pasteCfg.image = UIImage(systemName: "doc.on.clipboard")
        pasteCfg.imagePadding = 4
        pasteCfg.cornerStyle = .capsule
        pasteCfg.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10)
        pasteChipButton.configuration = pasteCfg
        pasteChipButton.isHidden = true
        pasteChipButton.addTarget(self, action: #selector(handleSmartPasteTap), for: .touchUpInside)

        suggestionStack.axis = .horizontal
        suggestionStack.spacing = 4
        suggestionStack.distribution = .fillEqually
        suggestionStack.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let centerContainer = UIStackView(arrangedSubviews: [suggestionStack, pasteChipButton])
        centerContainer.axis = .horizontal
        centerContainer.spacing = 4
        centerContainer.alignment = .center

        for btn in [gearButton, helpButton, undoButton] {
            btn.widthAnchor.constraint(equalToConstant: 32).isActive = true
            btn.heightAnchor.constraint(equalToConstant: 32).isActive = true
        }
        micButton.widthAnchor.constraint(equalToConstant: 38).isActive = true
        micButton.heightAnchor.constraint(equalToConstant: 32).isActive = true

        toolbarStack.addArrangedSubview(gearButton)
        toolbarStack.addArrangedSubview(helpButton)
        toolbarStack.addArrangedSubview(centerContainer)
        toolbarStack.addArrangedSubview(undoButton)
        toolbarStack.addArrangedSubview(micButton)
    }

    private func setupHelpPanel() {
        helpPanel.isHidden = true
        helpPanel.backgroundColor = UIColor.systemBackground
        helpPanel.layer.cornerRadius = 12

        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        helpPanel.addSubview(scroll)

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.semanticContentAttribute = .forceRightToLeft
        scroll.addSubview(stack)

        let titleLabel = UILabel()
        titleLabel.text = "راهنمای سریع کیبورد و دستورات صوتی"
        titleLabel.font = AvixFont.uiFont(size: 14, weight: .bold)
        titleLabel.textAlignment = .right

        let bodyLabel = UILabel()
        bodyLabel.numberOfLines = 0
        bodyLabel.textAlignment = .right
        bodyLabel.font = AvixFont.uiFont(size: 12, weight: .regular)
        bodyLabel.textColor = .secondaryLabel
        bodyLabel.text = """
        • نگه‌داشتن Space (ترک‌پد): حرکت نرم مکان‌نما بین کلمات
        • دوبار تپ سریع روی Space: درج نقطه (. )
        • تپ روی فا/EN یا 🌐: سوییچ فارسی / English (نگه‌داشتن 🌐: سوییچر سیستم)
        • دوبار تپ روی Shift: قفل حروف بزرگ / علائم فارسی
        • نگه‌داشتن کلیدها: انتخاب کاراکترهای فرعی
        • نگه‌داشتن Backspace: حذف پیوسته و سپس کلمه‌به‌کلمه
        • دستورات صوتی: «خط جدید»، «پاراگراف جدید»، «کاما»، «نقطه»، «علامت سوال»، «علامت تعجب»، «پرانتز باز/بسته»، «گیومه باز/بسته»
        """

        let closeButton = UIButton(type: .system)
        var closeCfg = UIButton.Configuration.filled()
        closeCfg.title = "بستن راهنما"
        closeCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { inc in
            var out = inc
            out.font = AvixFont.uiFont(size: 13, weight: .semibold)
            return out
        }
        closeCfg.cornerStyle = .medium
        closeButton.configuration = closeCfg
        closeButton.addTarget(self, action: #selector(handleHelpTap), for: .touchUpInside)

        stack.addArrangedSubview(titleLabel)
        stack.addArrangedSubview(bodyLabel)
        stack.addArrangedSubview(closeButton)

        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: helpPanel.leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: helpPanel.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: helpPanel.topAnchor, constant: 10),
            scroll.bottomAnchor.constraint(equalTo: helpPanel.bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor)
        ])
    }

    private func iconButtonConfig(systemImage: String, tint: UIColor) -> UIButton.Configuration {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: systemImage)
        config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        config.baseForegroundColor = tint
        config.contentInsets = .zero
        return config
    }

    private func makeToolbarIconButton(systemImage: String, label: String, action: Selector) -> UIButton {
        let button = UIButton(type: .system)
        button.configuration = iconButtonConfig(systemImage: systemImage, tint: .secondaryLabel)
        button.accessibilityLabel = label
        button.addTarget(self, action: action, for: .touchUpInside)
        return button
    }

    // MARK: - Canvas Wiring

    private func wireCanvasCallbacks() {
        canvasView.callbacks = KeyboardCanvasCallbacks(
            onText: { [weak self] val in self?.commitText(val) },
            onShift: { [weak self] in
                guard let self else { return }
                let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
                self.stateController.onShiftTapped(nowMs: nowMs)
                self.pushStateToCanvas()
            },
            onBackspaceDown: { [weak self] in self?.handleBackspaceDown() },
            onBackspaceUp: { [weak self] in self?.handleBackspaceUp() },
            onSpace: { [weak self] in self?.handleSpaceTap() },
            onTrackpadStart: { [weak self] in self?.haptics.trackpadActivated() },
            onTrackpadMove: { [weak self] offset in
                guard let self else { return }
                self.textDocumentProxy.adjustTextPosition(byCharacterOffset: offset)
                self.haptics.trackpadTick()
            },
            onTrackpadEnd: { [weak self] in
                guard let self else { return }
                self.lastLocalEditTime = 0
                self.syncBeforeCursorFromProxy()
                self.applyAutoCapitalizationIfNeeded()
                self.pushStateToCanvas()
                self.scheduleSuggestionRefresh()
            },
            onZwnj: { [weak self] in
                guard let self else { return }
                self.lastAutoCorrection = nil
                self.insertLocalText("\u{200C}")
                self.scheduleSuggestionRefresh()
            },
            onEnter: { [weak self] in self?.commitWordBoundary(trailing: "\n") },
            onSwitchLanguage: { [weak self] in self?.toggleLanguage() },
            onLongPressGlobe: { [weak self] in self?.advanceToNextInputMode() },
            onToggleSymbols: { [weak self] in
                guard let self else { return }
                self.stateController.toggleSymbols()
                self.pushStateToCanvas()
            },
            onToggleSymbolsPage: { [weak self] in
                guard let self else { return }
                self.stateController.toggleSymbolsPage()
                self.pushStateToCanvas()
            },
            onBackToLetters: { [weak self] in
                guard let self else { return }
                self.stateController.backToLetters()
                self.pushStateToCanvas()
            },
            onHaptic: { [weak self] in self?.haptics.keyTap() }
        )
    }

    private func pushStateToCanvas() {
        let state = stateController.state
        // Modern Face ID iPhones already display Apple's bottom globe bar (needsInputModeSwitchKey == false),
        // so show a clean "EN" / "فا" label instead of duplicating the globe icon.
        let showLangLabel = !needsInputModeSwitchKey
        canvasView.setKeyboardState(state, showLanguageLabel: showLangLabel, returnKeyStyle: currentReturnKeyStyle())
        heightConstraint?.constant = (state.panel == .numbers && !isShowingHelp) ? numberPadHeight : standardKeyboardHeight
    }

    private func currentReturnKeyStyle() -> ReturnKeyStyle {
        switch textDocumentProxy.returnKeyType ?? .default {
        case .search, .google, .yahoo: return .search
        case .send: return .send
        case .go, .route, .join: return .go
        case .next, .continue: return .next
        case .done: return .done
        default: return .default
        }
    }

    // MARK: - Text Editing & Cursor Cache

    private func syncBeforeCursorFromProxy() {
        cachedBeforeCursor = textDocumentProxy.documentContextBeforeInput ?? ""
    }

    private func insertLocalText(_ text: String) {
        textDocumentProxy.insertText(text)
        cachedBeforeCursor.append(text)
        if cachedBeforeCursor.count > 240 {
            cachedBeforeCursor = String(cachedBeforeCursor.suffix(240))
        }
        lastLocalEditTime = Date().timeIntervalSince1970
    }

    private func deleteLocalBackward(count: Int = 1) {
        guard count > 0 else { return }
        for _ in 0..<count {
            textDocumentProxy.deleteBackward()
            if !cachedBeforeCursor.isEmpty {
                cachedBeforeCursor.removeLast()
            }
        }
        lastLocalEditTime = Date().timeIntervalSince1970
    }

    private func toggleLanguage() {
        let nextLang = stateController.toggleLanguage()
        SharedConstants.keyboardLanguage = nextLang.rawValue
        applyAutoCapitalizationIfNeeded()
        pushStateToCanvas()
        scheduleSuggestionRefresh()
    }

    private func handleSpaceTap() {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let delta = nowMs - lastSpaceTapMs
        lastSpaceTapMs = nowMs

        if KeyboardStateController.shouldInsertDoubleSpacePeriod(
            beforeCursor: cachedBeforeCursor,
            timeDeltaMs: delta,
            enabled: SharedConstants.doubleSpacePeriodEnabled
        ) {
            deleteLocalBackward(count: 1)
            insertLocalText(". ")
            lastAutoCorrection = (original: "  ", corrected: ".", trailing: " ")
            lastSpaceTapMs = 0
            applyAutoCapitalizationIfNeeded()
            pushStateToCanvas()
            scheduleSuggestionRefresh()
            return
        }

        commitWordBoundary(trailing: " ")
    }

    private func commitText(_ value: String) {
        lastAutoCorrection = nil
        let isPunct = value.count == 1 && "،؛؟!.,;:?".contains(value)
        if isPunct {
            commitWordBoundary(trailing: value)
            return
        }
        insertLocalText(value)
        lastUndoInsertion = nil
        updateUndoButton()

        let prevShift = stateController.state.shiftState
        stateController.onCharacterCommitted()
        if prevShift == .once {
            pushStateToCanvas()
        }
        scheduleSuggestionRefresh()
    }

    private func commitWordBoundary(trailing: String) {
        let lang = stateController.state.language
        let (prevPrevWord, prevWord, currentWord) = extractContextWords(from: cachedBeforeCursor, language: lang)
        var didAutoCorrect = false

        if !currentWord.isEmpty {
            if SharedConstants.autoCorrectEnabled {
                if let prev = prevWord, lang == .persian,
                   let merged = suggestionEngine.checkTwoWordZwnjMerge(previousWord: prev, currentWord: currentWord),
                   cachedBeforeCursor.hasSuffix("\(prev) \(currentWord)") {
                    deleteLocalBackward(count: prev.count + 1 + currentWord.count)
                    insertLocalText(merged)
                    lastAutoCorrection = ("\(prev) \(currentWord)", merged, trailing)
                    didAutoCorrect = true
                } else {
                    let res = suggestionEngine.suggest(
                        rawWord: currentWord,
                        language: lang,
                        customReplacements: SharedConstants.customReplacements,
                        learnedWords: learnedMemory.words,
                        limit: 3,
                        isSuppressed: { [weak self] typed, cand in
                            self?.lmDB.isSuppressed(original: typed, corrected: cand) ?? false
                        }
                    )
                    if let target = res.autoCorrectTarget, target != currentWord {
                        deleteLocalBackward(count: currentWord.count)
                        insertLocalText(target)
                        lastAutoCorrection = (currentWord, target, trailing)
                        didAutoCorrect = true
                    }
                }
            }

            lmDB.recordTransition(prevPrevWord: prevPrevWord, previousWord: prevWord, currentWord: currentWord)
            learnedMemory = lmDB.snapshotMemory()
        }

        if !didAutoCorrect {
            lastAutoCorrection = nil
        }

        insertLocalText(trailing)
        applyAutoCapitalizationIfNeeded()
        pushStateToCanvas()
        scheduleSuggestionRefresh()
    }

    // MARK: - Accelerated Word-by-Word Backspace

    private func handleBackspaceDown() {
        cancelBackspaceTimers()
        backspaceRepeatCount = 0
        isWordDeleting = false
        performSingleBackspace(allowRevertAutoCorrect: true)

        let delayWork = DispatchWorkItem { [weak self] in
            self?.startBackspaceRepeatTimer()
        }
        backspaceDelayWork = delayWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.40, execute: delayWork)
    }

    private func handleBackspaceUp() {
        cancelBackspaceTimers()
    }

    private func startBackspaceRepeatTimer() {
        backspaceRepeatTimer?.invalidate()
        backspaceRepeatTimer = Timer.scheduledTimer(withTimeInterval: 0.065, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.backspaceRepeatCount += 1
            if self.backspaceRepeatCount >= 14 && !self.isWordDeleting {
                self.isWordDeleting = true
                timer.invalidate()
                self.startWordDeleteTimer()
                return
            }
            self.performSingleBackspace(allowRevertAutoCorrect: false)
        }
    }

    private func startWordDeleteTimer() {
        backspaceRepeatTimer?.invalidate()
        backspaceRepeatTimer = Timer.scheduledTimer(withTimeInterval: 0.14, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.performWordBackspace()
        }
    }

    private func cancelBackspaceTimers() {
        backspaceDelayWork?.cancel()
        backspaceDelayWork = nil
        backspaceRepeatTimer?.invalidate()
        backspaceRepeatTimer = nil
    }

    private func performSingleBackspace(allowRevertAutoCorrect: Bool) {
        if allowRevertAutoCorrect, let revert = lastAutoCorrection {
            let suffix = revert.corrected + revert.trailing
            if cachedBeforeCursor.hasSuffix(suffix) {
                deleteLocalBackward(count: suffix.count)
                let restoredOriginal = revert.original == "  " ? " " : revert.original
                insertLocalText(restoredOriginal + revert.trailing)
                if revert.original != "  " {
                    lmDB.recordRevert(original: revert.original, corrected: revert.corrected)
                }
                lastAutoCorrection = nil
                applyAutoCapitalizationIfNeeded()
                pushStateToCanvas()
                scheduleSuggestionRefresh()
                return
            }
            lastAutoCorrection = nil
        }

        deleteLocalBackward(count: 1)
        applyAutoCapitalizationIfNeeded()
        pushStateToCanvas()
        scheduleSuggestionRefresh()
    }

    private func performWordBackspace() {
        let before = cachedBeforeCursor
        guard !before.isEmpty else { return }

        var charsToDelete = 0
        var idx = before.endIndex
        // First eat trailing whitespace
        while idx > before.startIndex {
            let prev = before.index(before: idx)
            if before[prev].isWhitespace {
                charsToDelete += 1
                idx = prev
            } else {
                break
            }
        }
        // Then eat the preceding word up to whitespace or punctuation boundary
        while idx > before.startIndex {
            let prev = before.index(before: idx)
            let ch = before[prev]
            if ch.isWhitespace || ch == "\n" {
                break
            }
            charsToDelete += 1
            idx = prev
        }

        deleteLocalBackward(count: max(1, charsToDelete))
        applyAutoCapitalizationIfNeeded()
        pushStateToCanvas()
        scheduleSuggestionRefresh()
    }

    // MARK: - Auto-Capitalization

    private func applyAutoCapitalizationIfNeeded() {
        guard textDocumentProxy.autocapitalizationType != .none else { return }
        let lang = stateController.state.language
        if KeyboardStateController.shouldAutoCapitalize(beforeCursor: cachedBeforeCursor, language: lang) {
            stateController.setShiftOnceIfAutoCap()
        }
    }

    // MARK: - Async Off-Main-Thread Suggestions

    private enum ClipboardChipState {
        case none
        case pendingTranscript(String)
        case hasPasteboardStrings
    }

    private func scheduleSuggestionRefresh() {
        suggestionGen &+= 1
        let gen = suggestionGen
        let lang = stateController.state.language
        let before = cachedBeforeCursor
        let custom = SharedConstants.customReplacements
        let mem = learnedMemory
        let clipboardState = readClipboardChipState()
        let engine = suggestionEngine

        suggestionQueue.async { [weak self] in
            guard let self else { return }
            let (prevPrevWord, prevWord, currentWord) = Self.extractContextWords(from: before, language: lang)
            let results: [String]
            if !currentWord.isEmpty {
                results = engine.suggest(
                    rawWord: currentWord,
                    language: lang,
                    customReplacements: custom,
                    learnedWords: mem.words,
                    limit: 3
                ).suggestions
            } else if let prevWord, before.last?.isWhitespace == true {
                results = engine.suggestNextWord(
                    prevPrevWord: prevPrevWord,
                    previousWord: prevWord,
                    language: lang,
                    learnedBigrams: mem.bigrams,
                    learnedTrigrams: mem.trigrams,
                    limit: 3
                )
            } else {
                results = []
            }

            DispatchQueue.main.async { [weak self] in
                guard let self, self.suggestionGen == gen else { return }
                self.renderSuggestions(results, clipboardState: clipboardState)
            }
        }
    }

    private func renderSuggestions(_ results: [String], clipboardState: ClipboardChipState) {
        if results.isEmpty {
            let chipTitle: String?
            switch clipboardState {
            case .pendingTranscript(let text):
                chipTitle = text.count > 18 ? String(text.prefix(18)) + "…" : text
            case .hasPasteboardStrings:
                chipTitle = "پیست"
            case .none:
                chipTitle = nil
            }
            if let chipTitle {
                var cfg = pasteChipButton.configuration ?? UIButton.Configuration.tinted()
                cfg.attributedTitle = AttributedString(
                    NSAttributedString(string: chipTitle, attributes: [.font: AvixFont.uiFont(size: 12, weight: .medium)])
                )
                pasteChipButton.configuration = cfg
                pasteChipButton.isHidden = false
                suggestionStack.isHidden = true
                return
            }
        }

        pasteChipButton.isHidden = true
        suggestionStack.isHidden = false
        suggestionStack.arrangedSubviews.forEach {
            suggestionStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        for word in results {
            let btn = UIButton(type: .system)
            var cfg = UIButton.Configuration.plain()
            cfg.attributedTitle = AttributedString(
                NSAttributedString(
                    string: word,
                    attributes: [
                        .font: AvixFont.uiFont(size: 13, weight: .medium),
                        .foregroundColor: UIColor.label
                    ]
                )
            )
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 6)
            btn.configuration = cfg
            btn.titleLabel?.lineBreakMode = .byTruncatingTail
            btn.addAction(UIAction { [weak self] _ in
                self?.applySuggestion(word)
            }, for: .touchUpInside)
            suggestionStack.addArrangedSubview(btn)
        }
    }

    private func applySuggestion(_ suggestion: String) {
        haptics.keyTap()
        let lang = stateController.state.language
        let (prevPrevWord, prevWord, currentWord) = Self.extractContextWords(from: cachedBeforeCursor, language: lang)
        if !currentWord.isEmpty {
            deleteLocalBackward(count: currentWord.count)
        }
        let inserted = suggestion + " "
        insertLocalText(inserted)
        lastUndoInsertion = inserted
        lastAutoCorrection = nil
        updateUndoButton()

        lmDB.recordMultiWord(prevPrevWord: prevPrevWord, previousWord: prevWord, phrase: suggestion)
        learnedMemory = lmDB.snapshotMemory()
        scheduleSuggestionRefresh()
    }

    private func readClipboardChipState() -> ClipboardChipState {
        if let pending = SharedConstants.sharedDefaults?.string(forKey: SharedConstants.Keys.pendingTranscript)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !pending.isEmpty {
            return .pendingTranscript(pending)
        }
        if UIPasteboard.general.hasStrings {
            return .hasPasteboardStrings
        }
        return .none
    }

    private func extractContextWords(from before: String, language: KeyboardLanguage) -> (prevPrev: String?, prev: String?, current: String) {
        Self.extractContextWords(from: before, language: language)
    }

    private static func extractContextWords(from before: String, language: KeyboardLanguage) -> (prevPrev: String?, prev: String?, current: String) {
        guard !before.isEmpty else { return (nil, nil, "") }

        var idx = before.endIndex
        var current = ""
        if let last = before.last, WordSuggestionEngine.isWordChar(last, language: language) {
            while idx > before.startIndex {
                let prevIdx = before.index(before: idx)
                let ch = before[prevIdx]
                if WordSuggestionEngine.isWordChar(ch, language: language) {
                    current.append(ch)
                    idx = prevIdx
                } else {
                    break
                }
            }
            current = String(current.reversed())
        }

        let prefix = String(before[..<idx])
        let words = prefix
            .components(separatedBy: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".،؛؟!,:;()«»")))
            .filter { !$0.isEmpty }
        let prev = words.last
        let prevPrev = words.count >= 2 ? words[words.count - 2] : nil
        return (prevPrev, prev, current)
    }

    // MARK: - Toolbar Actions & App Group Handoff

    @objc private func handleGearTap() {
        haptics.keyTap()
        if let url = URL(string: SharedConstants.settingsURLString) {
            openContainerApp(url: url)
        }
    }

    @objc private func handleHelpTap() {
        haptics.keyTap()
        isShowingHelp.toggle()
        helpPanel.isHidden = !isShowingHelp
        canvasView.isHidden = isShowingHelp
        if isShowingHelp {
            canvasView.resetTouches()
        }
        heightConstraint?.constant = isShowingHelp ? standardKeyboardHeight : (stateController.state.panel == .numbers ? numberPadHeight : standardKeyboardHeight)
    }

    @objc private func handleUndoTap() {
        guard let last = lastUndoInsertion, !last.isEmpty else { return }
        if cachedBeforeCursor.hasSuffix(last) {
            haptics.keyTap()
            deleteLocalBackward(count: last.count)
        }
        lastUndoInsertion = nil
        updateUndoButton()
        scheduleSuggestionRefresh()
    }

    @objc private func handleSmartPasteTap() {
        let pending = SharedConstants.sharedDefaults?
            .string(forKey: SharedConstants.Keys.pendingTranscript)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let text: String?
        if let pending, !pending.isEmpty {
            text = pending
        } else {
            let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines)
            text = (clip?.isEmpty == false) ? clip : nil
        }
        guard let text, !text.isEmpty else { return }
        haptics.keyTap()
        let toInsert = text + " "
        insertLocalText(toInsert)
        lastUndoInsertion = toInsert
        updateUndoButton()
        SharedConstants.sharedDefaults?.removeObject(forKey: SharedConstants.Keys.pendingTranscript)
        SharedConstants.sharedDefaults?.synchronize()
        scheduleSuggestionRefresh()
    }

    @objc private func handleMicTap() {
        haptics.keyTap()
        if let url = URL(string: SharedConstants.dictateURLString) {
            openContainerApp(url: url)
        }
    }

    private func updateUndoButton() {
        undoButton.isEnabled = (lastUndoInsertion?.isEmpty == false)
    }

    private func handleAutoInsertIfNeeded() {
        guard let defaults = SharedConstants.sharedDefaults else { return }
        guard defaults.bool(forKey: SharedConstants.Keys.autoInsertPending) else { return }

        let pending = defaults.string(forKey: SharedConstants.Keys.pendingTranscript) ?? ""
        defaults.set(false, forKey: SharedConstants.Keys.autoInsertPending)
        guard !pending.isEmpty else {
            defaults.synchronize()
            return
        }

        let inserted = pending + " "
        insertLocalText(inserted)
        lastUndoInsertion = inserted
        updateUndoButton()
        defaults.removeObject(forKey: SharedConstants.Keys.pendingTranscript)
        defaults.synchronize()
    }

    private func applyInputHintFromProxy() {
        let saved = KeyboardLanguage.fromCode(SharedConstants.keyboardLanguage)
        let kType = textDocumentProxy.keyboardType ?? .default
        let hint: KeyboardInputHint
        switch kType {
        case .numberPad, .phonePad, .decimalPad, .numbersAndPunctuation, .asciiCapableNumberPad:
            hint = .numeric
        case .emailAddress, .URL, .asciiCapable, .twitter:
            hint = .emailOrURL
        default:
            hint = .normal
        }
        stateController.onInputStarted(hint: hint, savedLanguage: saved)
    }

    private func openContainerApp(url: URL) {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                application.open(url, options: [:], completionHandler: nil)
                return
            }
            responder = current.next
        }
        extensionContext?.open(url, completionHandler: nil)
    }
}
