import UIKit

@MainActor
enum Appearance {
    static func configure() {
        let ink = UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0xF2EFE6) : UIColor(hex: 0x0D1712) }
        let bar = UINavigationBar.appearance()
        bar.largeTitleTextAttributes = [.font: rounded(size: 34, weight: .heavy, style: .largeTitle), .foregroundColor: ink]
        bar.titleTextAttributes = [.font: rounded(size: 17, weight: .bold, style: .headline), .foregroundColor: ink]
    }

    private static func rounded(size: CGFloat, weight: UIFont.Weight, style: UIFont.TextStyle) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        let descriptor = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
        return UIFontMetrics(forTextStyle: style).scaledFont(for: UIFont(descriptor: descriptor, size: size))
    }
}
