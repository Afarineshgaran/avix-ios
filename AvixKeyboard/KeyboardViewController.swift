import UIKit

/// Lightweight iOS Keyboard Extension for Avix (آویکس).
/// IMPORTANT: Never load TinyASR inside this extension (iOS Jetsam cap is ~30-60 MB).
/// Audio capture and offline transcription happen inside AvixApp via App Groups.
final class KeyboardViewController: UIInputViewController {
    private let statusLabel = UILabel()
    private let micButton = UIButton(type: .system)

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        handleAutoInsertIfNeeded()
        refreshStatus()
    }

    private func setupUI() {
        view.backgroundColor = UIColor.secondarySystemBackground

        statusLabel.font = AvixFont.uiFont(size: 13, weight: .medium)
        statusLabel.textColor = .secondaryLabel
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 1
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.text = "کیبورد صوتی آفلاین آویکس"

        // Row 1: Mic icon + "شروع ضبط"
        var micConfig = UIButton.Configuration.filled()
        micConfig.title = "شروع ضبط"
        micConfig.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = AvixFont.uiFont(size: 16, weight: .semibold)
            return outgoing
        }
        micConfig.image = UIImage(systemName: "mic.fill")
        micConfig.imagePadding = 8
        micConfig.cornerStyle = .medium
        micButton.configuration = micConfig
        micButton.addTarget(self, action: #selector(handleMicTap), for: .touchUpInside)

        // Row 2: Backspace | Enter
        let backspaceButton = makeIconButton(systemImage: "delete.left", label: "پاک کردن", action: #selector(handleBackspaceTap))
        let returnButton = makeIconButton(systemImage: "return", label: "اینتر", action: #selector(handleReturnTap))

        let row2 = UIStackView(arrangedSubviews: [backspaceButton, returnButton])
        row2.axis = .horizontal
        row2.spacing = 10
        row2.distribution = .fillEqually

        // Row 3: . | ، | ؛ | « | » | ( | ) | ؟ | !
        // Because RTL mirrors paired brackets/guillemets when rendered in Persian text,
        // display the exact RTL visual glyph (isolated LTR) while inserting the logical Unicode char.
        let punctuationKeys: [(display: String, insert: String)] = [
            (".", "."),
            ("،", "،"),
            ("؛", "؛"),
            ("»", "«"),   // Persian opening guillemet (U+00AB renders as » in RTL)
            ("«", "»"),   // Persian closing guillemet (U+00BB renders as « in RTL)
            (")", "("),   // Persian opening paren (U+0028 renders as ) in RTL)
            ("(", ")"),   // Persian closing paren (U+0029 renders as ( in RTL)
            ("؟", "؟"),
            ("!", "!")
        ]
        let row3 = UIStackView(arrangedSubviews: punctuationKeys.map { makePunctuationButton(display: $0.display, insert: $0.insert) })
        row3.axis = .horizontal
        row3.spacing = 5
        row3.distribution = .fillEqually

        // Row 4: Cut | Copy | Paste
        let cutButton = makeIconButton(systemImage: "scissors", label: "کات", action: #selector(handleCutTap))
        let copyButton = makeIconButton(systemImage: "doc.on.doc", label: "کپی", action: #selector(handleCopyTap))
        let pasteButton = makeIconButton(systemImage: "doc.on.clipboard", label: "پیست", action: #selector(handlePasteTap))

        let row4 = UIStackView(arrangedSubviews: [cutButton, copyButton, pasteButton])
        row4.axis = .horizontal
        row4.spacing = 10
        row4.distribution = .fillEqually

        let mainStack = UIStackView(arrangedSubviews: [statusLabel, micButton, row2, row3, row4])
        mainStack.axis = .vertical
        mainStack.spacing = 8
        mainStack.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(mainStack)
        NSLayoutConstraint.activate([
            mainStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
            mainStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10),
            mainStack.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            mainStack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8),
            micButton.heightAnchor.constraint(equalToConstant: 46),
            row2.heightAnchor.constraint(equalToConstant: 40),
            row3.heightAnchor.constraint(equalToConstant: 36),
            row4.heightAnchor.constraint(equalToConstant: 40)
        ])
    }

    private func makeIconButton(systemImage: String, label: String, action: Selector) -> UIButton {
        var config = UIButton.Configuration.gray()
        config.image = UIImage(systemName: systemImage)
        config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
        config.cornerStyle = .medium
        let button = UIButton(type: .system)
        button.configuration = config
        button.accessibilityLabel = label
        button.addTarget(self, action: action, for: .touchUpInside)
        return button
    }

    private func makePunctuationButton(display: String, insert: String) -> UIButton {
        var config = UIButton.Configuration.gray()
        // Isolate display glyph as LTR so UIKit does not double-mirror our already-RTL-matched glyph.
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.baseWritingDirection = .leftToRight
        paragraphStyle.alignment = .center
        config.attributedTitle = AttributedString(
            NSAttributedString(
                string: "\u{2066}\(display)\u{2069}",
                attributes: [
                    .font: AvixFont.uiFont(size: 17, weight: .medium),
                    .paragraphStyle: paragraphStyle
                ]
            )
        )
        config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 2, bottom: 0, trailing: 2)
        config.cornerStyle = .small
        let button = UIButton(type: .system)
        button.configuration = config
        button.semanticContentAttribute = .forceLeftToRight
        button.addAction(UIAction { [weak self] _ in
            self?.textDocumentProxy.insertText(insert)
        }, for: .touchUpInside)
        return button
    }

    /// Automatically inserts transcript when returning from AvixApp dictation session.
    private func handleAutoInsertIfNeeded() {
        guard let defaults = SharedConstants.sharedDefaults else { return }
        guard defaults.bool(forKey: SharedConstants.Keys.autoInsertPending) else { return }

        let pending = defaults.string(forKey: SharedConstants.Keys.pendingTranscript) ?? ""
        defaults.set(false, forKey: SharedConstants.Keys.autoInsertPending)
        guard !pending.isEmpty else {
            defaults.synchronize()
            return
        }

        textDocumentProxy.insertText(pending + " ")
        defaults.removeObject(forKey: SharedConstants.Keys.pendingTranscript)
        defaults.synchronize()
        statusLabel.text = "متن درج شد ✓"
        statusLabel.textColor = .systemGreen
    }

    private func refreshStatus() {
        if statusLabel.text == "متن درج شد ✓" { return }

        let pending = SharedConstants.sharedDefaults?.string(forKey: SharedConstants.Keys.pendingTranscript) ?? ""
        if !pending.isEmpty {
            statusLabel.text = "آماده درج: \(shortPreview(pending))"
            statusLabel.textColor = .label
            return
        }

        let last = SharedConstants.sharedDefaults?.string(forKey: SharedConstants.Keys.lastTranscript) ?? ""
        if !last.isEmpty {
            statusLabel.text = "آخرین متن: \(shortPreview(last))"
            statusLabel.textColor = .secondaryLabel
        } else {
            statusLabel.text = "برای ضبط آفلاین روی میکروفون بزنید"
            statusLabel.textColor = .secondaryLabel
        }
    }

    private func shortPreview(_ text: String, maxChars: Int = 34) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxChars else { return trimmed }
        return String(trimmed.prefix(maxChars)) + "…"
    }

    @objc private func handleMicTap() {
        guard let url = URL(string: SharedConstants.dictateURLString) else { return }
        openContainerApp(url: url)
    }

    @objc private func handleBackspaceTap() {
        textDocumentProxy.deleteBackward()
    }

    @objc private func handleReturnTap() {
        textDocumentProxy.insertText("\n")
    }

    @objc private func handleCutTap() {
        if let selected = textDocumentProxy.selectedText, !selected.isEmpty {
            UIPasteboard.general.string = selected
            textDocumentProxy.deleteBackward()
            statusLabel.text = "کات شد ✓"
            statusLabel.textColor = .systemGreen
            return
        }
        statusLabel.text = "ابتدا متنی را انتخاب کنید"
        statusLabel.textColor = .secondaryLabel
    }

    @objc private func handleCopyTap() {
        if let selected = textDocumentProxy.selectedText, !selected.isEmpty {
            UIPasteboard.general.string = selected
            statusLabel.text = "کپی شد ✓"
            statusLabel.textColor = .systemGreen
            return
        }

        if let defaults = SharedConstants.sharedDefaults {
            if let pending = defaults.string(forKey: SharedConstants.Keys.pendingTranscript), !pending.isEmpty {
                UIPasteboard.general.string = pending
                statusLabel.text = "کپی شد ✓"
                statusLabel.textColor = .systemGreen
                return
            }
            if let last = defaults.string(forKey: SharedConstants.Keys.lastTranscript), !last.isEmpty {
                UIPasteboard.general.string = last
                statusLabel.text = "کپی شد ✓"
                statusLabel.textColor = .systemGreen
                return
            }
        }

        statusLabel.text = "متنی برای کپی نیست"
        statusLabel.textColor = .secondaryLabel
    }

    @objc private func handlePasteTap() {
        if let defaults = SharedConstants.sharedDefaults,
           let pending = defaults.string(forKey: SharedConstants.Keys.pendingTranscript),
           !pending.isEmpty {
            textDocumentProxy.insertText(pending + " ")
            defaults.removeObject(forKey: SharedConstants.Keys.pendingTranscript)
            defaults.synchronize()
            statusLabel.text = "درج شد ✓"
            statusLabel.textColor = .systemGreen
            return
        }

        if let clip = UIPasteboard.general.string, !clip.isEmpty {
            textDocumentProxy.insertText(clip)
            statusLabel.text = "درج شد ✓"
            statusLabel.textColor = .systemGreen
            return
        }

        if let last = SharedConstants.sharedDefaults?.string(forKey: SharedConstants.Keys.lastTranscript), !last.isEmpty {
            textDocumentProxy.insertText(last + " ")
            statusLabel.text = "درج شد ✓"
            statusLabel.textColor = .systemGreen
        } else {
            statusLabel.text = "کلیپ‌بورد خالی است"
            statusLabel.textColor = .secondaryLabel
        }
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
