import UIKit

/// Lightweight Samsung-style bilingual iOS Keyboard Extension for Avix (آویکس).
/// IMPORTANT: Never load TinyASR inside this extension (iOS Jetsam cap is ~30-60 MB).
/// Audio capture and offline Persian ASR run inside AvixApp via App Groups.
final class KeyboardViewController: UIInputViewController {
    private let stateController = KeyboardStateController(initialLanguage: KeyboardLanguage.fromCode(SharedConstants.keyboardLanguage))
    private let haptics = HapticFeedbackController()
    private let keyPreview = KeyPreviewPopup()
    private lazy var suggestionEngine: WordSuggestionEngine = .fromBundle(.main)

    private var learnedMemory = AvixLearnedMemory()
    private var lastAutoCorrection: (original: String, corrected: String)?
    private var lastUndoInsertion: String?
    private var heightConstraint: NSLayoutConstraint?

    private let rootStack = UIStackView()
    private let toolbarStack = UIStackView()
    private let suggestionStack = UIStackView()
    private let pasteChipButton = UIButton(type: .system)
    private let undoButton = UIButton(type: .system)
    private let helpButton = UIButton(type: .system)
    private let micButton = UIButton(type: .system)
    private let keysContainer = UIStackView()
    private let helpPanel = UIView()
    private var isShowingHelp = false

    private var activeSuggestions: [String] = []
    private var cachedClipboardPreview: String?
    private var backspaceTimer: Timer?
    private var backspaceRepeatTimer: Timer?
    private var longPressTimer: Timer?
    private var activeAltCommitted = false
    private weak var activeKeyButton: UIButton?

    private let standardKeyboardHeight: CGFloat = 266
    private let numberPadHeight: CGFloat = 224

    override func viewDidLoad() {
        super.viewDidLoad()
        learnedMemory = AvixLearnedMemory.load()
        setupRootUI()
        applyInputHintFromProxy()
        renderKeyboard()
        refreshSuggestions()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        learnedMemory = AvixLearnedMemory.load()
        haptics.prepare()
        applyInputHintFromProxy()
        handleAutoInsertIfNeeded()
        renderKeyboard()
        refreshSuggestions()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        refreshSuggestions()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            renderKeyboard()
        }
    }

    // MARK: - UI Setup

    private func setupRootUI() {
        view.backgroundColor = UIColor.secondarySystemBackground

        let hc = view.heightAnchor.constraint(equalToConstant: standardKeyboardHeight)
        hc.priority = .init(999)
        hc.isActive = true
        heightConstraint = hc

        rootStack.axis = .vertical
        rootStack.spacing = 6
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(rootStack)
        NSLayoutConstraint.activate([
            rootStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            rootStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
            rootStack.topAnchor.constraint(equalTo: view.topAnchor, constant: 5),
            rootStack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -6)
        ])

        setupToolbar()
        keysContainer.axis = .vertical
        keysContainer.spacing = 6
        keysContainer.distribution = .fillEqually
        keysContainer.semanticContentAttribute = .forceLeftToRight

        setupHelpPanel()

        rootStack.addArrangedSubview(toolbarStack)
        rootStack.addArrangedSubview(keysContainer)
        rootStack.addArrangedSubview(helpPanel)

        view.addSubview(keyPreview)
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
        • کشیدن انگشت روی فاصله یا تپ روی 🌐: سوییچ فارسی / English
        • نگه‌داشتن 🌐: انتخاب کیبورد دیگر سیستم
        • دوبار تپ روی Shift: قفل حروف بزرگ / علائم فارسی
        • نگه‌داشتن کلیدها: درج کاراکتر فرعی
        • «خط جدید» / «خط بعد» / «پاراگراف جدید» ← شکستن خط
        • «کاما» / «ویرگول» / «نقطه» / «علامت سوال» / «علامت تعجب»
        • «پرانتز باز/بسته» / «گیومه باز/بسته» / «دو نقطه» / «نقطه ویرگول»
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

    // MARK: - Keyboard Rendering

    private func renderKeyboard() {
        keysContainer.arrangedSubviews.forEach {
            keysContainer.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        let currentState = stateController.state
        heightConstraint?.constant = (currentState.panel == .numbers && !isShowingHelp) ? numberPadHeight : standardKeyboardHeight

        let rows = KeyboardLayouts.rows(for: currentState)
        for row in rows {
            let rowStack = UIStackView()
            rowStack.axis = .horizontal
            rowStack.spacing = 4
            rowStack.distribution = .fill
            rowStack.semanticContentAttribute = .forceLeftToRight

            let totalWeight = row.reduce(0.0) { $0 + $1.weight }
            var firstView: UIView?
            for spec in row {
                let keyView: UIView
                if spec.action == .spacer {
                    keyView = UIView()
                    keyView.isUserInteractionEnabled = false
                } else {
                    keyView = makeKeyButton(spec: spec)
                }
                rowStack.addArrangedSubview(keyView)
                if totalWeight > 0 {
                    let ratio = CGFloat(spec.weight / totalWeight)
                    keyView.widthAnchor.constraint(equalTo: rowStack.widthAnchor, multiplier: ratio, constant: -4 * (1 - ratio)).isActive = true
                }
                if firstView == nil { firstView = keyView }
            }
            keysContainer.addArrangedSubview(rowStack)
        }
    }

    private func makeKeyButton(spec: KeySpec) -> UIButton {
        let button = KeyButton(spec: spec)
        button.layer.cornerRadius = 7
        button.layer.shadowColor = UIColor.black.cgColor
        button.layer.shadowOpacity = traitCollection.userInterfaceStyle == .dark ? 0.35 : 0.14
        button.layer.shadowOffset = CGSize(width: 0, height: 1)
        button.layer.shadowRadius = 0.5

        let isAlt = spec.isAltStyle
        button.backgroundColor = isAlt ? altKeyBackgroundColor() : primaryKeyBackgroundColor()
        button.tintColor = .label

        if let iconType = spec.iconType {
            let imgName: String = switch iconType {
            case .shiftOff: "shift"
            case .shiftOn: "shift.fill"
            case .shiftLocked: "capslock.fill"
            case .backspace: "delete.left"
            case .globe: "globe"
            case .enter: "return"
            }
            button.setImage(UIImage(systemName: imgName), for: .normal)
            button.setPreferredSymbolConfiguration(UIImage.SymbolConfiguration(pointSize: 16, weight: .medium), forImageIn: .normal)
            if iconType == .shiftOn || iconType == .shiftLocked {
                button.tintColor = .systemBlue
            }
        } else {
            let fontSize: CGFloat = spec.action == .space ? 13 : (spec.label.count > 2 ? 12 : 18)
            let weight: AvixFont.Weight = isAlt ? .medium : .regular
            let displayText = spec.isolateLtr ? "\u{2066}\(spec.label)\u{2069}" : spec.label
            let ps = NSMutableParagraphStyle()
            ps.baseWritingDirection = spec.isolateLtr ? .leftToRight : .natural
            ps.alignment = .center
            button.setAttributedTitle(
                NSAttributedString(
                    string: displayText,
                    attributes: [
                        .font: AvixFont.uiFont(size: fontSize, weight: weight),
                        .foregroundColor: UIColor.label,
                        .paragraphStyle: ps
                    ]
                ),
                for: .normal
            )
            button.semanticContentAttribute = spec.isolateLtr ? .forceLeftToRight : .unspecified
        }

        if let hint = spec.hint, !hint.isEmpty {
            let hintLabel = UILabel()
            hintLabel.text = hint
            hintLabel.font = AvixFont.uiFont(size: 8.5, weight: .regular)
            hintLabel.textColor = .tertiaryLabel
            hintLabel.translatesAutoresizingMaskIntoConstraints = false
            hintLabel.isUserInteractionEnabled = false
            button.addSubview(hintLabel)
            NSLayoutConstraint.activate([
                hintLabel.topAnchor.constraint(equalTo: button.topAnchor, constant: 2),
                hintLabel.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -3)
            ])
        }

        switch spec.action {
        case .backspace:
            button.addTarget(self, action: #selector(handleBackspaceDown(_:)), for: .touchDown)
            button.addTarget(self, action: #selector(handleBackspaceUp(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        case .space:
            button.addTarget(self, action: #selector(handleSpaceTap), for: .touchUpInside)
            let swipeLeft = UISwipeGestureRecognizer(target: self, action: #selector(handleSpaceSwipe))
            swipeLeft.direction = .left
            let swipeRight = UISwipeGestureRecognizer(target: self, action: #selector(handleSpaceSwipe))
            swipeRight.direction = .right
            button.addGestureRecognizer(swipeLeft)
            button.addGestureRecognizer(swipeRight)
        case .switchLanguage:
            button.addTarget(self, action: #selector(handleGlobeTap), for: .touchUpInside)
            let lp = UILongPressGestureRecognizer(target: self, action: #selector(handleGlobeLongPress(_:)))
            lp.minimumPressDuration = 0.4
            button.addGestureRecognizer(lp)
        default:
            button.addTarget(self, action: #selector(handleKeyDown(_:)), for: .touchDown)
            button.addTarget(self, action: #selector(handleKeyUp(_:)), for: .touchUpInside)
            button.addTarget(self, action: #selector(handleKeyCancel(_:)), for: [.touchUpOutside, .touchCancel, .touchDragExit])
        }

        return button
    }

    private func primaryKeyBackgroundColor() -> UIColor {
        traitCollection.userInterfaceStyle == .dark ? UIColor(white: 0.36, alpha: 1) : .systemBackground
    }

    private func altKeyBackgroundColor() -> UIColor {
        traitCollection.userInterfaceStyle == .dark ? UIColor(white: 0.22, alpha: 1) : UIColor.systemGray4
    }

    // MARK: - Key Events

    @objc private func handleKeyDown(_ sender: KeyButton) {
        haptics.keyTap()
        activeAltCommitted = false
        activeKeyButton = sender
        sender.alpha = 0.72

        if case .text(let val) = sender.spec.action {
            let shown = sender.spec.isolateLtr ? sender.spec.label : val
            keyPreview.show(text: shown, isolateLtr: sender.spec.isolateLtr, above: sender, in: view)
        }

        longPressTimer?.invalidate()
        if let altText = sender.spec.altText, !altText.isEmpty {
            longPressTimer = Timer.scheduledTimer(withTimeInterval: 0.38, repeats: false) { [weak self, weak sender] _ in
                guard let self, let sender else { return }
                self.activeAltCommitted = true
                self.haptics.keyTap()
                self.keyPreview.show(text: altText, isolateLtr: false, above: sender, in: self.view)
            }
        }
    }

    @objc private func handleKeyUp(_ sender: KeyButton) {
        longPressTimer?.invalidate()
        longPressTimer = nil
        sender.alpha = 1.0
        keyPreview.hide()
        defer {
            activeAltCommitted = false
            activeKeyButton = nil
        }

        if activeAltCommitted, let altText = sender.spec.altText {
            commitText(altText)
            return
        }

        switch sender.spec.action {
        case .text(let val):
            commitText(val)
        case .shift:
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            stateController.onShiftTapped(nowMs: nowMs)
            renderKeyboard()
        case .zwnj:
            lastAutoCorrection = nil
            textDocumentProxy.insertText("\u{200C}")
        case .enter:
            commitWordBoundary(trailing: "\n")
        case .toggleSymbols:
            stateController.toggleSymbols()
            renderKeyboard()
        case .toggleSymbolsPage:
            stateController.toggleSymbolsPage()
            renderKeyboard()
        case .backToLetters:
            stateController.backToLetters()
            renderKeyboard()
        default:
            break
        }
    }

    @objc private func handleKeyCancel(_ sender: KeyButton) {
        longPressTimer?.invalidate()
        longPressTimer = nil
        sender.alpha = 1.0
        keyPreview.hide()
        activeAltCommitted = false
        activeKeyButton = nil
    }

    @objc private func handleSpaceTap() {
        haptics.keyTap()
        commitWordBoundary(trailing: " ")
    }

    @objc private func handleSpaceSwipe() {
        haptics.keyTap()
        let nextLang = stateController.toggleLanguage()
        SharedConstants.keyboardLanguage = nextLang.rawValue
        renderKeyboard()
        refreshSuggestions()
    }

    @objc private func handleGlobeTap() {
        haptics.keyTap()
        let nextLang = stateController.toggleLanguage()
        SharedConstants.keyboardLanguage = nextLang.rawValue
        renderKeyboard()
        refreshSuggestions()
    }

    @objc private func handleGlobeLongPress(_ gesture: UILongPressGestureRecognizer) {
        if gesture.state == .began {
            haptics.keyTap()
            advanceToNextInputMode()
        }
    }

    @objc private func handleBackspaceDown(_ sender: KeyButton) {
        haptics.keyTap()
        sender.alpha = 0.72
        performSingleBackspace(allowRevertAutoCorrect: true)

        backspaceTimer?.invalidate()
        backspaceRepeatTimer?.invalidate()
        backspaceTimer = Timer.scheduledTimer(withTimeInterval: 0.42, repeats: false) { [weak self] _ in
            self?.backspaceRepeatTimer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
                self?.performSingleBackspace(allowRevertAutoCorrect: false)
            }
        }
    }

    @objc private func handleBackspaceUp(_ sender: KeyButton) {
        sender.alpha = 1.0
        backspaceTimer?.invalidate()
        backspaceTimer = nil
        backspaceRepeatTimer?.invalidate()
        backspaceRepeatTimer = nil
    }

    private func performSingleBackspace(allowRevertAutoCorrect: Bool) {
        if allowRevertAutoCorrect, let revert = lastAutoCorrection {
            let before = textDocumentProxy.documentContextBeforeInput ?? ""
            if before.hasSuffix(revert.corrected + " ") {
                for _ in 0..<(revert.corrected.count + 1) {
                    textDocumentProxy.deleteBackward()
                }
                textDocumentProxy.insertText(revert.original + " ")
                lastAutoCorrection = nil
                refreshSuggestions()
                return
            }
            lastAutoCorrection = nil
        }
        textDocumentProxy.deleteBackward()
        refreshSuggestions()
    }

    private func commitText(_ value: String) {
        lastAutoCorrection = nil
        let isPunct = value.count == 1 && "،؛؟!.,;:?".contains(value)
        if isPunct {
            commitWordBoundary(trailing: value)
            return
        }
        textDocumentProxy.insertText(value)
        lastUndoInsertion = nil
        updateUndoButton()

        let prevShift = stateController.state.shiftState
        stateController.onCharacterCommitted()
        if prevShift == .once {
            renderKeyboard()
        }
        refreshSuggestions()
    }

    private func commitWordBoundary(trailing: String) {
        let lang = stateController.state.language
        let (prevPrevWord, prevWord, currentWord) = extractContextWords(language: lang)
        var didAutoCorrect = false

        if !currentWord.isEmpty {
            // Optional auto-correction (default OFF)
            if SharedConstants.autoCorrectEnabled {
                if let prev = prevWord, lang == .persian,
                   let merged = suggestionEngine.checkTwoWordZwnjMerge(previousWord: prev, currentWord: currentWord) {
                    let deleteLen = prev.count + 1 + currentWord.count
                    let before = textDocumentProxy.documentContextBeforeInput ?? ""
                    if before.hasSuffix("\(prev) \(currentWord)") {
                        for _ in 0..<deleteLen { textDocumentProxy.deleteBackward() }
                        textDocumentProxy.insertText(merged)
                        lastAutoCorrection = ("\(prev) \(currentWord)", merged)
                        didAutoCorrect = true
                    }
                } else {
                    let res = suggestionEngine.suggest(
                        rawWord: currentWord,
                        language: lang,
                        customReplacements: SharedConstants.customReplacements,
                        learnedWords: learnedMemory.words,
                        limit: 3
                    )
                    if let target = res.autoCorrectTarget, target != currentWord {
                        for _ in 0..<currentWord.count { textDocumentProxy.deleteBackward() }
                        textDocumentProxy.insertText(target)
                        lastAutoCorrection = (currentWord, target)
                        didAutoCorrect = true
                    }
                }
            }

            learnedMemory.recordTransition(prevPrevWord: prevPrevWord, previousWord: prevWord, currentWord: currentWord)
            learnedMemory.save()
        }

        if !didAutoCorrect {
            lastAutoCorrection = nil
        }

        textDocumentProxy.insertText(trailing)
        refreshSuggestions()
    }

    // MARK: - Suggestions & Clipboard Chip

    private func refreshSuggestions() {
        let lang = stateController.state.language
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        let (prevPrevWord, prevWord, currentWord) = extractContextWords(language: lang)

        let results: [String]
        if !currentWord.isEmpty {
            results = suggestionEngine.suggest(
                rawWord: currentWord,
                language: lang,
                customReplacements: SharedConstants.customReplacements,
                learnedWords: learnedMemory.words,
                limit: 3
            ).suggestions
        } else if let prevWord, before.last?.isWhitespace == true {
            results = suggestionEngine.suggestNextWord(
                prevPrevWord: prevPrevWord,
                previousWord: prevWord,
                language: lang,
                learnedBigrams: learnedMemory.bigrams,
                learnedTrigrams: learnedMemory.trigrams,
                limit: 3
            )
        } else {
            results = []
        }

        activeSuggestions = results

        // Show smart clipboard paste chip when there are no active mid-sentence predictions
        let clipText = readClipboardCandidate()
        let showPasteChip = results.isEmpty && clipText != nil
        if showPasteChip, let clipText {
            cachedClipboardPreview = clipText
            let short = clipText.count > 18 ? String(clipText.prefix(18)) + "…" : clipText
            var cfg = pasteChipButton.configuration ?? UIButton.Configuration.tinted()
            cfg.attributedTitle = AttributedString(
                NSAttributedString(string: short, attributes: [.font: AvixFont.uiFont(size: 12, weight: .medium)])
            )
            pasteChipButton.configuration = cfg
            pasteChipButton.isHidden = false
            suggestionStack.isHidden = true
            return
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
        let (prevPrevWord, prevWord, currentWord) = extractContextWords(language: lang)
        if !currentWord.isEmpty {
            for _ in 0..<currentWord.count { textDocumentProxy.deleteBackward() }
        }
        let inserted = suggestion + " "
        textDocumentProxy.insertText(inserted)
        lastUndoInsertion = inserted
        lastAutoCorrection = nil
        updateUndoButton()

        learnedMemory.recordMultiWord(prevPrevWord: prevPrevWord, previousWord: prevWord, phrase: suggestion)
        learnedMemory.save()
        refreshSuggestions()
    }

    private func readClipboardCandidate() -> String? {
        if let pending = SharedConstants.sharedDefaults?.string(forKey: SharedConstants.Keys.pendingTranscript),
           !pending.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return pending
        }
        if let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
           !clip.isEmpty {
            return clip
        }
        return nil
    }

    private func extractContextWords(language: KeyboardLanguage) -> (prevPrev: String?, prev: String?, current: String) {
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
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
        keysContainer.isHidden = isShowingHelp
        heightConstraint?.constant = isShowingHelp ? standardKeyboardHeight : (stateController.state.panel == .numbers ? numberPadHeight : standardKeyboardHeight)
    }

    @objc private func handleUndoTap() {
        guard let last = lastUndoInsertion, !last.isEmpty else { return }
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        if before.hasSuffix(last) {
            haptics.keyTap()
            for _ in 0..<last.count {
                textDocumentProxy.deleteBackward()
            }
        }
        lastUndoInsertion = nil
        updateUndoButton()
        refreshSuggestions()
    }

    @objc private func handleSmartPasteTap() {
        guard let text = readClipboardCandidate(), !text.isEmpty else { return }
        haptics.keyTap()
        let toInsert = text + " "
        textDocumentProxy.insertText(toInsert)
        lastUndoInsertion = toInsert
        updateUndoButton()
        SharedConstants.sharedDefaults?.removeObject(forKey: SharedConstants.Keys.pendingTranscript)
        SharedConstants.sharedDefaults?.synchronize()
        refreshSuggestions()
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
        textDocumentProxy.insertText(inserted)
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
        case .emailAddress, .URL, .asciiCapable, .twitter, .webSearch:
            hint = kType == .webSearch ? .normal : .emailOrURL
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

private final class KeyButton: UIButton {
    let spec: KeySpec

    init(spec: KeySpec) {
        self.spec = spec
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
