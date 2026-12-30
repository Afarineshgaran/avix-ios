import UIKit

/// Soft, configurable haptic feedback controller for AvixKeyboard.
final class HapticFeedbackController {
    private let generator = UIImpactFeedbackGenerator(style: .light)

    func prepare() {
        generator.prepare()
    }

    func keyTap() {
        guard SharedConstants.vibrationEnabled else { return }
        let percent = SharedConstants.vibrationIntensity
        guard percent > 0 else { return }
        let intensity = CGFloat(percent) / 100.0
        generator.impactOccurred(intensity: intensity)
    }
}
