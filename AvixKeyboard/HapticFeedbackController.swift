import UIKit

/// Soft, configurable haptic feedback controller for AvixKeyboard.
final class HapticFeedbackController {
    private let keyGenerator = UIImpactFeedbackGenerator(style: .light)
    private let trackpadStartGenerator = UIImpactFeedbackGenerator(style: .medium)
    private let selectionGenerator = UISelectionFeedbackGenerator()

    func prepare() {
        keyGenerator.prepare()
        trackpadStartGenerator.prepare()
        selectionGenerator.prepare()
    }

    func keyTap() {
        guard SharedConstants.vibrationEnabled else { return }
        let percent = SharedConstants.vibrationIntensity
        guard percent > 0 else { return }
        keyGenerator.impactOccurred(intensity: CGFloat(percent) / 100.0)
    }

    func trackpadActivated() {
        guard SharedConstants.vibrationEnabled else { return }
        trackpadStartGenerator.impactOccurred(intensity: 0.75)
    }

    func trackpadTick() {
        guard SharedConstants.vibrationEnabled else { return }
        selectionGenerator.selectionChanged()
    }
}
