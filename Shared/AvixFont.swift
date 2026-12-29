import SwiftUI
import UIKit

enum AvixFont {
    enum Weight {
        case regular
        case medium
        case semibold
        case bold

        var postScriptName: String {
            switch self {
            case .regular: return "Vazirmatn-Regular"
            case .medium: return "Vazirmatn-Regular_Medium"
            case .semibold: return "Vazirmatn-Regular_SemiBold"
            case .bold: return "Vazirmatn-Regular_Bold"
            }
        }
    }

    static func uiFont(size: CGFloat, weight: Weight = .regular) -> UIFont {
        if let font = UIFont(name: weight.postScriptName, size: size) {
            return font
        }
        return UIFont(name: "Vazirmatn-Regular", size: size) ?? .systemFont(ofSize: size)
    }

    static func swiftUIFont(size: CGFloat, weight: Weight = .regular) -> Font {
        .custom(weight.postScriptName, size: size)
    }

    /// Configures UIKit appearance so Navigation titles and Bar buttons also use Vazirmatn.
    static func configureUIKitAppearance() {
        let navAppearance = UINavigationBarAppearance()
        navAppearance.configureWithDefaultBackground()
        navAppearance.titleTextAttributes = [.font: uiFont(size: 17, weight: .semibold)]
        navAppearance.largeTitleTextAttributes = [.font: uiFont(size: 32, weight: .bold)]
        UINavigationBar.appearance().standardAppearance = navAppearance
        UINavigationBar.appearance().compactAppearance = navAppearance
        UINavigationBar.appearance().scrollEdgeAppearance = navAppearance

        let barButtonAttributes: [NSAttributedString.Key: Any] = [.font: uiFont(size: 16, weight: .medium)]
        UIBarButtonItem.appearance().setTitleTextAttributes(barButtonAttributes, for: .normal)
        UIBarButtonItem.appearance().setTitleTextAttributes(barButtonAttributes, for: .highlighted)
    }
}
