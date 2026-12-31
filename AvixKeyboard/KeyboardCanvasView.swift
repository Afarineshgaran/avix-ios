import UIKit

struct KeyboardCanvasCallbacks {
    var onText: (String) -> Void
    var onShift: () -> Void
    var onBackspaceDown: () -> Void
    var onBackspaceUp: () -> Void
    var onSpace: () -> Void
    var onTrackpadStart: () -> Void
    var onTrackpadMove: (_ logicalCharOffset: Int) -> Void
    var onTrackpadEnd: () -> Void
    var onZwnj: () -> Void
    var onEnter: () -> Void
    var onSwitchLanguage: () -> Void
    var onLongPressGlobe: () -> Void
    var onToggleSymbols: () -> Void
    var onToggleSymbolsPage: () -> Void
    var onBackToLetters: () -> Void
    var onHaptic: () -> Void
}

/// Single-view Core Graphics keyboard engine with:
/// - Zero dead zones (midpoint-expanded touch rects + nearest-key fallback)
/// - Multi-touch two-thumb rollover commit & Shift transition preservation
/// - Native iOS Light/Dark palette, bevel shadow, dynamic Return key, and Spacebar Trackpad
/// - In-hierarchy single & multi-option long-press previews (no extra UIButton tree)
final class KeyboardCanvasView: UIView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }

    var callbacks: KeyboardCanvasCallbacks?
    weak var previewOverlay: KeyPreviewOverlayView?

    private let cornerRadius: CGFloat = 5.5
    private let shadowOffsetY: CGFloat = 1.0
    private let gapHStandard: Double = 5.5
    private let gapHDense: Double = 3.5
    private let gapV: Double = 9.0
    private let gapVNumberRow: Double = 7.0
    private let longPressDelay: TimeInterval = 0.38
    private let trackpadHoldDelay: TimeInterval = 0.35
    private let globeLongPressDelay: TimeInterval = 0.40
    private let trackpadNormalStepPt: CGFloat = 11.0
    private let trackpadFastStepPt: CGFloat = 7.0
    private let trackpadFastVelocityPt: CGFloat = 16.0

    private var currentState: KeyboardUiState = KeyboardUiState()
    private var showLanguageLabel = true
    private var returnKeyStyle: ReturnKeyStyle = .default
    private var geometry = KeyboardLayoutGeometry(width: 0, height: 0, keys: [])
    private var isTrackpadActive = false
    private var trackpadAccumulatedX: CGFloat = 0
    private var trackpadLastX: CGFloat = 0

    private var activeTouches: [ActiveTouch] = []
    private var symbolCache: [KeyIcon: UIImage] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isExclusiveTouch = false
        backgroundColor = .clear
        contentMode = .redraw
        preloadSymbols()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            setNeedsDisplay()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        recomputeGeometry()
        setNeedsDisplay()
    }

    func setKeyboardState(
        _ state: KeyboardUiState,
        showLanguageLabel: Bool,
        returnKeyStyle: ReturnKeyStyle
    ) {
        let prev = currentState
        let panelOrLangChanged = prev.panel != state.panel || prev.language != state.language || self.showLanguageLabel != showLanguageLabel
        self.currentState = state
        self.showLanguageLabel = showLanguageLabel
        self.returnKeyStyle = returnKeyStyle
        recomputeGeometry()

        if panelOrLangChanged {
            resetTouches()
        } else {
            // Shift-only change: remap active touches by (rowIndex, colIndex) so rollover isn't dropped.
            var kept: [ActiveTouch] = []
            for ptr in activeTouches {
                if let remapped = findPlacedKey(rowIndex: ptr.currentKey.rowIndex, colIndex: ptr.currentKey.colIndex) {
                    ptr.currentKey = remapped
                    kept.append(ptr)
                } else {
                    cancelTouchSideEffects(ptr)
                }
            }
            activeTouches = kept
        }
        setNeedsDisplay()
    }

    func resetTouches() {
        let wasTrackpad = isTrackpadActive
        for ptr in activeTouches {
            cancelTouchSideEffects(ptr)
        }
        activeTouches.removeAll()
        isTrackpadActive = false
        trackpadAccumulatedX = 0
        previewOverlay?.dismissImmediate()
        if wasTrackpad {
            callbacks?.onTrackpadEnd()
        }
        setNeedsDisplay()
    }

    // MARK: - Drawing

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), !geometry.keys.isEmpty else { return }
        let isDark = traitCollection.userInterfaceStyle == .dark

        let keyFill = isDark ? UIColor(red: 0x53/255, green: 0x53/255, blue: 0x55/255, alpha: 1) : .white
        let keyPressedFill = isDark ? UIColor(red: 0x6E/255, green: 0x6E/255, blue: 0x72/255, alpha: 1) : UIColor(red: 0xE5/255, green: 0xE7/255, blue: 0xEB/255, alpha: 1)
        let altFill = isDark ? UIColor(red: 0x32/255, green: 0x32/255, blue: 0x34/255, alpha: 1) : UIColor(red: 0xAE/255, green: 0xB3/255, blue: 0xBE/255, alpha: 1)
        let altPressedFill = isDark ? UIColor(red: 0x48/255, green: 0x48/255, blue: 0x4A/255, alpha: 1) : UIColor(red: 0x8E/255, green: 0x95/255, blue: 0xA3/255, alpha: 1)
        let shiftActiveFill = isDark ? UIColor(red: 0xD1/255, green: 0xD1/255, blue: 0xD6/255, alpha: 1) : .white
        let shadowColor = UIColor.black.withAlphaComponent(isDark ? 0.55 : 0.28)
        let trackpadSpaceHighlight = isDark ? UIColor(white: 0.45, alpha: 1) : UIColor(white: 0.90, alpha: 1)
        let contentAlpha: CGFloat = isTrackpadActive ? 0.12 : 1.0

        for key in geometry.keys {
            let spec = key.spec
            let kRect = CGRect(
                x: key.visualRect.left,
                y: key.visualRect.top,
                width: key.visualRect.width,
                height: key.visualRect.height
            )
            let pressed = isKeyPressed(rowIndex: key.rowIndex, colIndex: key.colIndex)
            let isShiftActive = spec.iconType == .shiftOn || spec.iconType == .shiftLocked
            let isAccentEnter = spec.action == .enter && returnKeyStyle.isAccentBlue

            // 1pt bottom bevel shadow
            let shadowRect = kRect.offsetBy(dx: 0, dy: shadowOffsetY)
            shadowColor.setFill()
            UIBezierPath(roundedRect: shadowRect, cornerRadius: cornerRadius).fill()

            // Key body fill
            let fill: UIColor
            if isTrackpadActive && spec.action == .space {
                fill = trackpadSpaceHighlight
            } else if isAccentEnter {
                fill = pressed ? UIColor.systemBlue.withAlphaComponent(0.8) : .systemBlue
            } else if isShiftActive {
                fill = shiftActiveFill
            } else if spec.isAltStyle {
                fill = pressed ? altPressedFill : altFill
            } else {
                fill = pressed ? keyPressedFill : keyFill
            }
            fill.setFill()
            UIBezierPath(roundedRect: kRect, cornerRadius: cornerRadius).fill()

            // Label / icon
            let fgBase: UIColor
            if isAccentEnter {
                fgBase = .white
            } else if isShiftActive {
                fgBase = isDark ? .black : .label
            } else if spec.action == .space {
                fgBase = .secondaryLabel
            } else {
                fgBase = .label
            }
            let fgColor = fgBase.withAlphaComponent(contentAlpha)

            if spec.action == .enter, let title = returnKeyStyle.title(for: currentState.language) {
                drawCenteredText(
                    title,
                    in: kRect,
                    font: AvixFont.uiFont(size: 13.5, weight: .semibold),
                    color: fgColor,
                    forceLtr: false
                )
            } else if let iconType = spec.iconType, let image = symbolCache[iconType] {
                let tinted = image.withTintColor(fgColor, renderingMode: .alwaysOriginal)
                let iconSize = min(20, min(kRect.width, kRect.height) * 0.56)
                let drawRect = CGRect(
                    x: kRect.midX - iconSize * 0.5,
                    y: kRect.midY - iconSize * 0.5,
                    width: iconSize,
                    height: iconSize
                )
                tinted.draw(in: drawRect)
            } else if !spec.label.isEmpty {
                let font = fontForKey(key)
                let text = spec.isolateLtr ? "\u{2066}\(spec.label)\u{2069}" : spec.label
                drawCenteredText(text, in: kRect, font: font, color: fgColor, forceLtr: spec.isolateLtr)
            }

            // Subtle top-right alternate character hint
            if !isTrackpadActive, let hint = spec.hint, !hint.isEmpty {
                let hintAttrs: [NSAttributedString.Key: Any] = [
                    .font: AvixFont.uiFont(size: 8.5, weight: .regular),
                    .foregroundColor: UIColor.secondaryLabel.withAlphaComponent(0.65)
                ]
                let nsHint = hint as NSString
                let hSize = nsHint.size(withAttributes: hintAttrs)
                nsHint.draw(
                    at: CGPoint(x: kRect.maxX - hSize.width - 3, y: kRect.minY + 1.5),
                    withAttributes: hintAttrs
                )
            }
        }
        _ = ctx
    }

    private func fontForKey(_ key: PlacedKey) -> UIFont {
        switch key.spec.action {
        case .space, .toggleSymbols, .toggleSymbolsPage, .backToLetters, .switchLanguage:
            return AvixFont.uiFont(size: 13, weight: .medium)
        case .zwnj:
            return AvixFont.uiFont(size: 11, weight: .medium)
        default:
            if key.isNumberPad { return AvixFont.uiFont(size: 21, weight: .regular) }
            if key.isNumberRow { return AvixFont.uiFont(size: 16, weight: .regular) }
            if key.rowKeyCount >= 12 { return AvixFont.uiFont(size: 18.5, weight: .regular) }
            return AvixFont.uiFont(size: 20.5, weight: .regular)
        }
    }

    private func drawCenteredText(_ text: String, in rect: CGRect, font: UIFont, color: UIColor, forceLtr: Bool) {
        let ps = NSMutableParagraphStyle()
        ps.alignment = .center
        ps.baseWritingDirection = forceLtr ? .leftToRight : .natural
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: ps
        ]
        let nsText = text as NSString
        let size = nsText.size(withAttributes: attrs)
        let drawRect = CGRect(
            x: rect.minX,
            y: rect.midY - size.height * 0.5,
            width: rect.width,
            height: size.height
        )
        nsText.draw(in: drawRect, withAttributes: attrs)
    }

    // MARK: - Touch Handling (Multi-Touch Rollover + Trackpad + Long-Press)

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let id = ObjectIdentifier(touch)
            let pt = touch.location(in: self)

            if let staleIdx = activeTouches.firstIndex(where: { $0.id == id }) {
                let stale = activeTouches.remove(at: staleIdx)
                cancelTouchSideEffects(stale)
            }

            guard let initialKey = geometry.findKey(atX: Double(pt.x), y: Double(pt.y)) else { continue }

            // Two-thumb rollover: commit any other active uncommitted text touch BEFORE resolving
            // the new touch's action so Shift(.once) -> .off transitions apply cleanly.
            if case .text = initialKey.spec.action {
                var rolloverValues: [String] = []
                for other in activeTouches {
                    if case .text(let val) = other.currentKey.spec.action,
                       !other.alreadyCommitted, !other.longPressed {
                        cancelLongPress(other)
                        other.alreadyCommitted = true
                        rolloverValues.append(val)
                    }
                }
                for val in rolloverValues {
                    callbacks?.onText(val)
                }
            }

            let resolvedKey = geometry.findKey(atX: Double(pt.x), y: Double(pt.y)) ?? initialKey
            let ptr = ActiveTouch(id: id, currentKey: resolvedKey, downPoint: pt)
            activeTouches.append(ptr)

            switch resolvedKey.spec.action {
            case .text(let val):
                playFeedback()
                let shown = resolvedKey.spec.isolateLtr ? resolvedKey.spec.label : val
                previewOverlay?.showSingle(
                    text: shown,
                    isolateLtr: resolvedKey.spec.isolateLtr,
                    above: cgRect(from: resolvedKey.visualRect),
                    anchorView: self
                )
                if !resolvedKey.spec.altTexts.isEmpty {
                    scheduleTextLongPress(ptr)
                }

            case .backspace:
                playFeedback()
                callbacks?.onBackspaceDown()

            case .space:
                trackpadLastX = pt.x
                trackpadAccumulatedX = 0
                scheduleTrackpadHold(ptr)

            case .switchLanguage:
                scheduleGlobeLongPress(ptr)

            case .shift:
                ptr.alreadyCommitted = true
                playFeedback()
                callbacks?.onShift()

            case .zwnj, .enter, .toggleSymbols, .toggleSymbolsPage, .backToLetters:
                playFeedback()

            case .spacer:
                break
            }
        }
        setNeedsDisplay()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        var dirty = false
        for touch in touches {
            let id = ObjectIdentifier(touch)
            guard let ptr = activeTouches.first(where: { $0.id == id }) else { continue }
            let pt = touch.location(in: self)

            if ptr.isTrackpad {
                let dx = pt.x - trackpadLastX
                trackpadLastX = pt.x
                trackpadAccumulatedX += dx
                let step = abs(dx) >= trackpadFastVelocityPt ? trackpadFastStepPt : trackpadNormalStepPt
                while abs(trackpadAccumulatedX) >= step {
                    let moveRight = trackpadAccumulatedX > 0
                    trackpadAccumulatedX -= moveRight ? step : -step
                    // In RTL Persian, moving visually right moves backward in logical string offset (-1);
                    // in LTR English, moving visually right moves forward (+1).
                    let logicalOffset: Int
                    if currentState.language == .persian {
                        logicalOffset = moveRight ? -1 : 1
                    } else {
                        logicalOffset = moveRight ? 1 : -1
                    }
                    callbacks?.onTrackpadMove(logicalOffset)
                }
                continue
            }

            if case .text = ptr.currentKey.spec.action {
                if ptr.longPressed && ptr.currentKey.spec.altTexts.count > 1 {
                    previewOverlay?.updateSelectedOption(atXInAnchor: pt.x, anchorView: self)
                    continue
                }
                if !ptr.alreadyCommitted && !ptr.longPressed {
                    if let hit = geometry.findKey(atX: Double(pt.x), y: Double(pt.y)),
                       case .text(let val) = hit.spec.action,
                       (hit.rowIndex != ptr.currentKey.rowIndex || hit.colIndex != ptr.currentKey.colIndex),
                       hit.visualRect.contains(x: Double(pt.x), y: Double(pt.y)) {
                        cancelLongPress(ptr)
                        ptr.currentKey = hit
                        let shown = hit.spec.isolateLtr ? hit.spec.label : val
                        previewOverlay?.showSingle(
                            text: shown,
                            isolateLtr: hit.spec.isolateLtr,
                            above: cgRect(from: hit.visualRect),
                            anchorView: self
                        )
                        if !hit.spec.altTexts.isEmpty {
                            scheduleTextLongPress(ptr)
                        }
                        dirty = true
                    }
                }
            }
        }
        if dirty { setNeedsDisplay() }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let id = ObjectIdentifier(touch)
            guard let idx = activeTouches.firstIndex(where: { $0.id == id }) else { continue }
            let ptr = activeTouches.remove(at: idx)
            cancelLongPress(ptr)

            if ptr.isTrackpad {
                isTrackpadActive = false
                trackpadAccumulatedX = 0
                callbacks?.onTrackpadEnd()
                continue
            }

            let action = ptr.currentKey.spec.action
            if !ptr.alreadyCommitted {
                switch action {
                case .text(let val):
                    if !hasActiveUncommittedTextTouch() {
                        previewOverlay?.dismissDelayed()
                    }
                    let output: String
                    if ptr.longPressed {
                        if ptr.currentKey.spec.altTexts.count > 1,
                           let picked = previewOverlay?.selectedOptionValue {
                            output = picked
                        } else {
                            output = ptr.currentKey.spec.altText ?? val
                        }
                    } else {
                        output = val
                    }
                    callbacks?.onText(output)

                case .backspace:
                    callbacks?.onBackspaceUp()

                case .space:
                    playFeedback()
                    callbacks?.onSpace()

                case .switchLanguage:
                    if !ptr.longPressed {
                        playFeedback()
                        callbacks?.onSwitchLanguage()
                    }

                case .zwnj: callbacks?.onZwnj()
                case .enter: callbacks?.onEnter()
                case .toggleSymbols: callbacks?.onToggleSymbols()
                case .toggleSymbolsPage: callbacks?.onToggleSymbolsPage()
                case .backToLetters: callbacks?.onBackToLetters()
                case .shift, .spacer: break
                }
            } else if case .text = action, !hasActiveUncommittedTextTouch() {
                previewOverlay?.dismissDelayed()
            }
        }
        setNeedsDisplay()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        resetTouches()
    }

    // MARK: - Timers

    private func scheduleTextLongPress(_ ptr: ActiveTouch) {
        let work = DispatchWorkItem { [weak self, weak ptr] in
            guard let self, let ptr,
                  self.activeTouches.contains(where: { $0 === ptr }),
                  !ptr.alreadyCommitted, !ptr.longPressed else { return }
            let alts = ptr.currentKey.spec.altTexts
            guard !alts.isEmpty else { return }
            ptr.longPressed = true
            self.callbacks?.onHaptic()
            let rect = self.cgRect(from: ptr.currentKey.visualRect)
            if alts.count > 1 {
                self.previewOverlay?.showOptions(alts, selectedIndex: 0, above: rect, anchorView: self)
            } else {
                self.previewOverlay?.showSingle(text: alts[0], isolateLtr: false, above: rect, anchorView: self)
            }
        }
        ptr.longPressWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + longPressDelay, execute: work)
    }

    private func scheduleTrackpadHold(_ ptr: ActiveTouch) {
        let work = DispatchWorkItem { [weak self, weak ptr] in
            guard let self, let ptr,
                  self.activeTouches.contains(where: { $0 === ptr }),
                  !ptr.isTrackpad else { return }
            ptr.isTrackpad = true
            self.isTrackpadActive = true
            self.trackpadAccumulatedX = 0
            self.callbacks?.onTrackpadStart()
            self.setNeedsDisplay()
        }
        ptr.longPressWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + trackpadHoldDelay, execute: work)
    }

    private func scheduleGlobeLongPress(_ ptr: ActiveTouch) {
        let work = DispatchWorkItem { [weak self, weak ptr] in
            guard let self, let ptr,
                  self.activeTouches.contains(where: { $0 === ptr }),
                  !ptr.alreadyCommitted, !ptr.longPressed else { return }
            ptr.longPressed = true
            self.callbacks?.onHaptic()
            self.callbacks?.onLongPressGlobe()
        }
        ptr.longPressWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + globeLongPressDelay, execute: work)
    }

    private func cancelLongPress(_ ptr: ActiveTouch) {
        ptr.longPressWorkItem?.cancel()
        ptr.longPressWorkItem = nil
    }

    private func cancelTouchSideEffects(_ ptr: ActiveTouch) {
        cancelLongPress(ptr)
        if case .backspace = ptr.currentKey.spec.action {
            callbacks?.onBackspaceUp()
        }
    }

    // MARK: - Helpers

    private func playFeedback() {
        callbacks?.onHaptic()
        if SharedConstants.soundClickEnabled {
            UIDevice.current.playInputClick()
        }
    }

    private func recomputeGeometry() {
        guard bounds.width > 0, bounds.height > 0 else {
            geometry = KeyboardLayoutGeometry(width: 0, height: 0, keys: [])
            return
        }
        let rows = KeyboardLayouts.rows(for: currentState, showLanguageLabel: showLanguageLabel)
        geometry = KeyboardLayoutGeometry.compute(
            rows: rows,
            width: Double(bounds.width),
            height: Double(bounds.height),
            isNumberPad: currentState.panel == .numbers,
            gapHStandard: gapHStandard,
            gapHDense: gapHDense,
            gapV: gapV,
            gapVNumberRow: gapVNumberRow
        )
    }

    private func findPlacedKey(rowIndex: Int, colIndex: Int) -> PlacedKey? {
        geometry.keys.first { $0.rowIndex == rowIndex && $0.colIndex == colIndex }
    }

    private func isKeyPressed(rowIndex: Int, colIndex: Int) -> Bool {
        activeTouches.contains { $0.currentKey.rowIndex == rowIndex && $0.currentKey.colIndex == colIndex }
    }

    private func hasActiveUncommittedTextTouch() -> Bool {
        activeTouches.contains {
            if case .text = $0.currentKey.spec.action, !$0.alreadyCommitted { return true }
            return false
        }
    }

    private func cgRect(from r: KeyRect) -> CGRect {
        CGRect(x: r.left, y: r.top, width: r.width, height: r.height)
    }

    private func preloadSymbols() {
        let cfg = UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
        symbolCache[.shiftOff] = UIImage(systemName: "shift", withConfiguration: cfg)
        symbolCache[.shiftOn] = UIImage(systemName: "shift.fill", withConfiguration: cfg)
        symbolCache[.shiftLocked] = UIImage(systemName: "capslock.fill", withConfiguration: cfg)
        symbolCache[.backspace] = UIImage(systemName: "delete.left", withConfiguration: cfg)
        symbolCache[.globe] = UIImage(systemName: "globe", withConfiguration: cfg)
        symbolCache[.enter] = UIImage(systemName: "return", withConfiguration: cfg)
    }

    private final class ActiveTouch {
        let id: ObjectIdentifier
        var currentKey: PlacedKey
        let downPoint: CGPoint
        var alreadyCommitted = false
        var longPressed = false
        var isTrackpad = false
        var longPressWorkItem: DispatchWorkItem?

        init(id: ObjectIdentifier, currentKey: PlacedKey, downPoint: CGPoint) {
            self.id = id
            self.currentKey = currentKey
            self.downPoint = downPoint
        }
    }
}
