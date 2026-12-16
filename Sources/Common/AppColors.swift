import SwiftUI
import UIKit

/// Shared by the desk, native navigation, the reader and device controls.
struct AppColors {
    // The global accent asset also drives SwiftUI controls that inherit their tint.
    static let uiAccentBlue = UIColor(named: "AccentColor") ?? .systemBlue
    static let accentBlue = Color(uiColor: uiAccentBlue)
    static let uiBackground = UIColor(named: "AppLaunchBackground") ?? .systemBackground
    static let paper = Color(uiColor: uiBackground)
    static let background = paper

    /// Medium teal keeps status indicators distinct from primary labels.
    static let uiAccentTeal = UIColor { traits in
        if traits.accessibilityContrast == .high {
            return traits.userInterfaceStyle == .dark ? .white : .black
        }
        return traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.34, green: 0.78, blue: 0.69, alpha: 1)
            : UIColor(red: 0.075, green: 0.42, blue: 0.38, alpha: 1)
    }
    static let accentTeal = Color(uiColor: uiAccentTeal)

    // White labels need a deeper blue than the dark-mode foreground tint.
    static let uiActionFill = UIColor(red: 53 / 255, green: 107 / 255, blue: 239 / 255, alpha: 1)
    static let actionFill = Color(uiColor: uiActionFill)
    static let uiBindingEnd = UIColor(red: 30 / 255, green: 78 / 255, blue: 190 / 255, alpha: 1)
    static let bindingCGColors = [uiActionFill.cgColor, uiBindingEnd.cgColor]
    private static let bindingColors = [actionFill, Color(uiColor: uiBindingEnd)]
    static let binding = LinearGradient(colors: bindingColors, startPoint: .top, endPoint: .bottom)
    static let accentGradient = LinearGradient(colors: bindingColors, startPoint: .topLeading, endPoint: .bottomTrailing)
    static let horizontalGradient = LinearGradient(colors: bindingColors, startPoint: .leading, endPoint: .trailing)

    // MARK: Primary Interactive Surface (Unified CTA & Active Pill Tokens)

    /// Unified high-contrast surface for primary CTA buttons and active filter/tab pills:
    /// editorial ink (black) in Light Mode, crisp light surface in Dark Mode.
    static let uiPrimaryButtonFill = UIColor { traits in
        if traits.accessibilityContrast == .high {
            return traits.userInterfaceStyle == .dark ? .white : .black
        }
        return traits.userInterfaceStyle == .dark
            ? UIColor(white: 0.94, alpha: 1)
            : UIColor(red: 20 / 255, green: 21 / 255, blue: 24 / 255, alpha: 1)
    }
    static let primaryButtonFill = Color(uiColor: uiPrimaryButtonFill)

    /// Foreground ink paired with `primaryButtonFill`: white in Light Mode, deep ink in Dark Mode.
    static let uiPrimaryButtonForeground = UIColor { traits in
        if traits.accessibilityContrast == .high {
            return traits.userInterfaceStyle == .dark ? .black : .white
        }
        return traits.userInterfaceStyle == .dark
            ? UIColor(white: 0.08, alpha: 1)
            : .white
    }
    static let primaryButtonForeground = Color(uiColor: uiPrimaryButtonForeground)

    static let uiCardBackground = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 26 / 255, green: 28 / 255, blue: 32 / 255, alpha: 1)
            : .white
    }
    static let cardBackground = Color(uiColor: uiCardBackground)

    /// Reader theme surfaces (aligned with `docs/design-system.md`).
    static let readerSepiaBackground = UIColor(red: 244 / 255, green: 236 / 255, blue: 216 / 255, alpha: 1)
    static let readerSepiaText = UIColor(red: 67 / 255, green: 52 / 255, blue: 34 / 255, alpha: 1)
    static let readerDarkBackground = UIColor(red: 18 / 255, green: 19 / 255, blue: 22 / 255, alpha: 1)
    static let readerDarkText = UIColor(red: 235 / 255, green: 237 / 255, blue: 242 / 255, alpha: 1)

    // MARK: Text

    /// Prefer system labels for Dynamic Type / accessibility; design-system
    /// hex values are close enough via semantic system colors.
    static let primaryText = Color(.label)
    static let secondaryText = Color(.secondaryLabel)
    static let tertiaryText = Color(.tertiaryLabel)

    // MARK: Components

    static let progressTrack = Color.primary.opacity(0.06)

    /// Major card corner radius from design system.
    static let cardCornerRadius: CGFloat = 16
}

extension Font {
    /// Large titles. iOS has no Chinese serif, so Chinese uses the glyphs cut by scripts/make-title-font.py.
    static func serifTitle(size: CGFloat, weight: Weight = .bold) -> Font {
        AppAppearancePreferences.language == .simplifiedChinese
            ? .custom("PagePilotSong-ExtraBold", fixedSize: size)
            : .system(size: size, weight: weight, design: .serif)
    }
}
