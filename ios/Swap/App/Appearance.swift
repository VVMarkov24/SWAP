import UIKit

/// New York for navigation titles; UIKit appearance is the only hook for the system bar.
@MainActor
enum Appearance {
    static func configure() {
        let ink = UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0xEEF3F0) : UIColor(hex: 0x0B1A15) }
        let large = serif(size: 34, weight: .semibold, style: .largeTitle)
        let inline = serif(size: 17, weight: .semibold, style: .headline)
        let bar = UINavigationBar.appearance()
        bar.largeTitleTextAttributes = [.font: large, .foregroundColor: ink]
        bar.titleTextAttributes = [.font: inline, .foregroundColor: ink]
    }

    private static func serif(size: CGFloat, weight: UIFont.Weight, style: UIFont.TextStyle) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        let descriptor = base.fontDescriptor.withDesign(.serif) ?? base.fontDescriptor
        return UIFontMetrics(forTextStyle: style).scaledFont(for: UIFont(descriptor: descriptor, size: size))
    }
}
