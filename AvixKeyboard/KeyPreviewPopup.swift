import UIKit

/// Floating Samsung-style key preview popup shown above touched character keys.
final class KeyPreviewPopup: UIView {
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isHidden = true
        backgroundColor = UIColor.systemBackground
        layer.cornerRadius = 10
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.22
        layer.shadowRadius = 6
        layer.shadowOffset = CGSize(width: 0, height: 2)
        layer.borderWidth = 0.5
        layer.borderColor = UIColor.separator.cgColor

        label.textAlignment = .center
        label.textColor = .label
        label.font = AvixFont.uiFont(size: 24, weight: .semibold)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(text: String, isolateLtr: Bool, above keyView: UIView, in container: UIView) {
        let rendered = isolateLtr ? "\u{2066}\(text)\u{2069}" : text
        let ps = NSMutableParagraphStyle()
        ps.baseWritingDirection = isolateLtr ? .leftToRight : .natural
        ps.alignment = .center
        label.attributedText = NSAttributedString(
            string: rendered,
            attributes: [
                .font: AvixFont.uiFont(size: 24, weight: .semibold),
                .foregroundColor: UIColor.label,
                .paragraphStyle: ps
            ]
        )

        let keyFrame = keyView.convert(keyView.bounds, to: container)
        let popupWidth = max(keyFrame.width * 1.25, 42)
        let popupHeight: CGFloat = 52
        var originX = keyFrame.midX - popupWidth / 2
        originX = max(4, min(originX, container.bounds.width - popupWidth - 4))
        let originY = max(2, keyFrame.minY - popupHeight - 4)

        frame = CGRect(x: originX, y: originY, width: popupWidth, height: popupHeight)
        container.bringSubviewToFront(self)
        isHidden = false
    }

    func hide() {
        isHidden = true
    }
}
