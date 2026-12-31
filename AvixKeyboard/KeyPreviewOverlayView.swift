import UIKit

/// Lightweight in-hierarchy overlay view for native iOS single-key preview callouts
/// and horizontal multi-option long-press character pickers.
final class KeyPreviewOverlayView: UIView {
    private enum Mode {
        case hidden
        case single(text: String, isolateLtr: Bool, cardRect: CGRect)
        case options(items: [String], selectedIndex: Int, barRect: CGRect, itemWidth: CGFloat)
    }

    private var mode: Mode = .hidden
    private var dismissWorkItem: DispatchWorkItem?

    private let singleWidth: CGFloat = 52
    private let singleHeight: CGFloat = 58
    private let optionWidth: CGFloat = 38
    private let optionHeight: CGFloat = 46
    private let optionPadding: CGFloat = 5
    private let marginAbove: CGFloat = 6
    private let edgeMarginH: CGFloat = 4
    private let edgeMarginTop: CGFloat = 2
    private let cornerRadius: CGFloat = 9
    private let dismissDelay: TimeInterval = 0.055

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        contentMode = .redraw
        accessibilityElementsHidden = true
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

    func showSingle(text: String, isolateLtr: Bool, above keyRectInAnchor: CGRect, anchorView: UIView) {
        cancelPendingDismiss()
        guard !text.isEmpty else {
            dismissImmediate()
            return
        }
        let converted = anchorView.convert(keyRectInAnchor, to: self)
        let w = max(singleWidth, converted.width * 1.25)
        var left = converted.midX - w * 0.5
        if bounds.width > 0 {
            let maxLeft = max(edgeMarginH, bounds.width - w - edgeMarginH)
            left = min(max(left, edgeMarginH), maxLeft)
        }
        let top = max(edgeMarginTop, converted.minY - singleHeight - marginAbove)
        mode = .single(text: text, isolateLtr: isolateLtr, cardRect: CGRect(x: left, y: top, width: w, height: singleHeight))
        setNeedsDisplay()
    }

    func showOptions(_ items: [String], selectedIndex: Int, above keyRectInAnchor: CGRect, anchorView: UIView) {
        cancelPendingDismiss()
        guard !items.isEmpty else {
            dismissImmediate()
            return
        }
        let converted = anchorView.convert(keyRectInAnchor, to: self)
        let totalW = CGFloat(items.count) * optionWidth + optionPadding * 2
        let clampedW = bounds.width > 0 ? min(totalW, bounds.width - edgeMarginH * 2) : totalW
        let itemW = (clampedW - optionPadding * 2) / CGFloat(items.count)

        var left = converted.midX - clampedW * 0.5
        if bounds.width > 0 {
            let maxLeft = max(edgeMarginH, bounds.width - clampedW - edgeMarginH)
            left = min(max(left, edgeMarginH), maxLeft)
        }
        let top = max(edgeMarginTop, converted.minY - optionHeight - marginAbove)
        let clampedIdx = min(max(selectedIndex, 0), items.count - 1)
        mode = .options(
            items: items,
            selectedIndex: clampedIdx,
            barRect: CGRect(x: left, y: top, width: clampedW, height: optionHeight),
            itemWidth: itemW
        )
        setNeedsDisplay()
    }

    func updateSelectedOption(atXInAnchor x: CGFloat, anchorView: UIView) {
        guard case .options(let items, let currentIdx, let barRect, let itemW) = mode,
              itemW > 0, !items.isEmpty else { return }
        let pt = anchorView.convert(CGPoint(x: x, y: 0), to: self)
        let rawIdx = Int(floor((pt.x - (barRect.minX + optionPadding)) / itemW))
        let clamped = min(max(rawIdx, 0), items.count - 1)
        if clamped != currentIdx {
            mode = .options(items: items, selectedIndex: clamped, barRect: barRect, itemWidth: itemW)
            setNeedsDisplay()
        }
    }

    var selectedOptionValue: String? {
        guard case .options(let items, let idx, _, _) = mode, items.indices.contains(idx) else {
            return nil
        }
        return items[idx]
    }

    func dismissDelayed() {
        cancelPendingDismiss()
        let work = DispatchWorkItem { [weak self] in
            self?.dismissImmediate()
        }
        dismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + dismissDelay, execute: work)
    }

    func dismissImmediate() {
        cancelPendingDismiss()
        if case .hidden = mode { return }
        mode = .hidden
        setNeedsDisplay()
    }

    private func cancelPendingDismiss() {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let isDark = traitCollection.userInterfaceStyle == .dark
        let cardFill = isDark ? UIColor(white: 0.36, alpha: 1) : UIColor.white
        let borderColor = isDark ? UIColor(white: 0.50, alpha: 0.6) : UIColor(white: 0.72, alpha: 0.6)
        let shadowColor = UIColor.black.withAlphaComponent(isDark ? 0.5 : 0.22).cgColor

        switch mode {
        case .hidden:
            return

        case .single(let text, let isolateLtr, let cardRect):
            drawCard(ctx: ctx, rect: cardRect, fill: cardFill, border: borderColor, shadow: shadowColor)
            let display = isolateLtr ? "\u{2066}\(text)\u{2069}" : text
            drawCenteredText(display, in: cardRect, font: AvixFont.uiFont(size: 26, weight: .semibold), color: .label, forceLtr: isolateLtr)

        case .options(let items, let selectedIdx, let barRect, let itemW):
            drawCard(ctx: ctx, rect: barRect, fill: cardFill, border: borderColor, shadow: shadowColor)
            for (idx, item) in items.enumerated() {
                let itemRect = CGRect(
                    x: barRect.minX + optionPadding + CGFloat(idx) * itemW,
                    y: barRect.minY + optionPadding,
                    width: itemW,
                    height: barRect.height - optionPadding * 2
                )
                let isSelected = idx == selectedIdx
                if isSelected {
                    let pill = UIBezierPath(roundedRect: itemRect.insetBy(dx: 1, dy: 0), cornerRadius: 6)
                    UIColor.systemBlue.setFill()
                    pill.fill()
                }
                drawCenteredText(
                    item,
                    in: itemRect,
                    font: AvixFont.uiFont(size: 20, weight: isSelected ? .semibold : .regular),
                    color: isSelected ? .white : .label,
                    forceLtr: false
                )
            }
        }
    }

    private func drawCard(ctx: CGContext, rect: CGRect, fill: UIColor, border: UIColor, shadow: CGColor) {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 6, color: shadow)
        let path = UIBezierPath(roundedRect: rect, cornerRadius: cornerRadius)
        fill.setFill()
        path.fill()
        ctx.restoreGState()

        let strokePath = UIBezierPath(roundedRect: rect, cornerRadius: cornerRadius)
        border.setStroke()
        strokePath.lineWidth = 0.6
        strokePath.stroke()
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
}
