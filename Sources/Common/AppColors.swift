import SwiftUI
import UIKit

struct AppColors {
    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> UIColor {
        UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1)
    }

    private static func dynamic(light: UIColor, dark: UIColor, hcLight: UIColor? = nil, hcDark: UIColor? = nil) -> UIColor {
        UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            if traits.accessibilityContrast == .high, let hc = isDark ? hcDark : hcLight { return hc }
            return isDark ? dark : light
        }
    }

    static let uiAccentBlue = UIColor(named: "AccentColor") ?? .systemBlue
    static let accentBlue = Color(uiColor: uiAccentBlue)
    static let uiBackground = UIColor(named: "AppLaunchBackground") ?? .systemBackground
    static let paper = Color(uiColor: uiBackground)
    static let background = paper

    static let uiAccentTeal = dynamic(
        light: UIColor(red: 0.075, green: 0.42, blue: 0.38, alpha: 1),
        dark: UIColor(red: 0.34, green: 0.78, blue: 0.69, alpha: 1),
        hcLight: .black, hcDark: .white
    )
    static let accentTeal = Color(uiColor: uiAccentTeal)

    static let uiActionFill = rgb(53, 107, 239)
    static let actionFill = Color(uiColor: uiActionFill)
    static let uiBindingEnd = rgb(30, 78, 190)
    static let bindingCGColors = [uiActionFill.cgColor, uiBindingEnd.cgColor]
    private static let bindingColors = [actionFill, Color(uiColor: uiBindingEnd)]
    static let binding = LinearGradient(colors: bindingColors, startPoint: .top, endPoint: .bottom)
    static let accentGradient = LinearGradient(colors: bindingColors, startPoint: .topLeading, endPoint: .bottomTrailing)
    static let horizontalGradient = LinearGradient(colors: bindingColors, startPoint: .leading, endPoint: .trailing)

    static let uiPrimaryButtonFill = dynamic(
        light: rgb(20, 21, 24), dark: UIColor(white: 0.94, alpha: 1), hcLight: .black, hcDark: .white
    )
    static let primaryButtonFill = Color(uiColor: uiPrimaryButtonFill)

    static let uiPrimaryButtonForeground = dynamic(
        light: .white, dark: UIColor(white: 0.08, alpha: 1), hcLight: .white, hcDark: .black
    )
    static let primaryButtonForeground = Color(uiColor: uiPrimaryButtonForeground)

    static let uiCardBackground = dynamic(light: .white, dark: rgb(26, 28, 32))
    static let cardBackground = Color(uiColor: uiCardBackground)

    static let readerSepiaBackground = rgb(244, 236, 216)
    static let readerSepiaText = rgb(67, 52, 34)
    static let readerDarkBackground = rgb(18, 19, 22)
    static let readerDarkText = rgb(235, 237, 242)

    static let primaryText = Color(.label)
    static let secondaryText = Color(.secondaryLabel)
    static let tertiaryText = Color(.tertiaryLabel)
    static let progressTrack = Color.primary.opacity(0.06)
    static let cardCornerRadius: CGFloat = 16
}

extension Font {
    static func serifTitle(size: CGFloat, weight: Weight = .bold) -> Font {
        AppAppearancePreferences.language == .simplifiedChinese
            ? .custom("PagePilotSong-ExtraBold", fixedSize: size)
            : .system(size: size, weight: weight, design: .serif)
    }
}
