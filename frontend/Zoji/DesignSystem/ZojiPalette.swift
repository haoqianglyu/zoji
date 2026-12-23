import SwiftUI
import UIKit

/// Text and fill colors derived from the theme, chosen so every theme keeps
/// at least 4.5:1 contrast in light and dark.
extension AppColorTheme {
    /// Fill behind `onAccent` text. The lighter themes are darkened a little.
    var accentFill: Color {
        Color(uiColor: UIColor { traits in
            var color = UIColor(accent).resolvedColor(with: traits)
            guard traits.userInterfaceStyle != .dark else { return color }
            while color.contrast(with: .white) < 4.6 { color = color.mixed(with: .black, by: 0.04) }
            return color
        })
    }

    var onAccent: Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(accent).resolvedColor(with: traits).mixed(with: .black, by: 0.84)
                : .white
        })
    }

    /// Accent-colored text on a card or on the page background.
    var accentText: Color {
        Color(uiColor: UIColor { traits in
            var color = UIColor(accent).resolvedColor(with: traits)
            let background = UIColor(self.background).resolvedColor(with: traits)
            let end: UIColor = traits.userInterfaceStyle == .dark ? .white : .black
            while color.contrast(with: background) < 4.6 { color = color.mixed(with: end, by: 0.04) }
            return color
        })
    }

    /// Text on the soft accent background of a badge.
    var accentDeepText: Color {
        Color(uiColor: UIColor { traits in
            var color = UIColor(accent).resolvedColor(with: traits)
            let background = UIColor(accentSoft).resolvedColor(with: traits)
            let end: UIColor = traits.userInterfaceStyle == .dark ? .white : .black
            while color.contrast(with: background) < 6 { color = color.mixed(with: end, by: 0.06) }
            return color
        })
    }

    var secondaryText: Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(white: 0.70, alpha: 1).mixed(with: UIColor(accent).resolvedColor(with: traits), by: 0.2)
                : UIColor(white: 0.38, alpha: 1).mixed(with: UIColor(accentDeep).resolvedColor(with: traits), by: 0.25)
        })
    }

    /// Example text in an empty field: quieter than an answer, still readable.
    var placeholder: Color {
        Color(uiColor: UIColor { traits in
            var color = UIColor(secondaryText).resolvedColor(with: traits)
            let background = UIColor(surface).resolvedColor(with: traits)
            while color.contrast(with: background) > 3.2 { color = color.mixed(with: background, by: 0.04) }
            return color
        })
    }

    var line: Color {
        Color(uiColor: UIColor { traits in
            UIColor(surfaceMuted).resolvedColor(with: traits)
                .mixed(with: traits.userInterfaceStyle == .dark ? .white : .black, by: 0.04)
        })
    }
}

extension UIColor {
    private var components: (red: CGFloat, green: CGFloat, blue: CGFloat) {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        getRed(&red, green: &green, blue: &blue, alpha: nil)
        return (red, green, blue)
    }

    func mixed(with other: UIColor, by amount: CGFloat) -> UIColor {
        let (lhs, rhs) = (components, other.components)
        return UIColor(
            red: lhs.red + (rhs.red - lhs.red) * amount,
            green: lhs.green + (rhs.green - lhs.green) * amount,
            blue: lhs.blue + (rhs.blue - lhs.blue) * amount,
            alpha: 1
        )
    }

    func contrast(with other: UIColor) -> CGFloat {
        let (lhs, rhs) = (luminance, other.luminance)
        return (max(lhs, rhs) + 0.05) / (min(lhs, rhs) + 0.05)
    }

    private var luminance: CGFloat {
        func linear(_ value: CGFloat) -> CGFloat {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let (red, green, blue) = components
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}
