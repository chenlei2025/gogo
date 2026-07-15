import SwiftUI
#if canImport(AppKit)
import AppKit
#endif
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Design tokens

enum GogoTheme {
    static let brand = Color(light: (0.04, 0.42, 0.45), dark: (0.30, 0.78, 0.80))
    static let ink = Color(light: (0.09, 0.14, 0.16), dark: (0.93, 0.95, 0.96))
    static let muted = Color(light: (0.42, 0.46, 0.48), dark: (0.62, 0.66, 0.68))

    static let surface = Color.gogoWindowBackground
    static let elevated = Color.gogoControlBackground
    static let hairline = Color.gogoSeparator.opacity(0.55)

    static let folder = Color(light: (0.12, 0.45, 0.70), dark: (0.45, 0.72, 0.92))
    static let matchName = Color(light: (0.12, 0.50, 0.36), dark: (0.45, 0.82, 0.62))
    static let matchExt = Color(light: (0.52, 0.28, 0.48), dark: (0.82, 0.62, 0.78))

    static let danger = Color(light: (0.75, 0.18, 0.18), dark: (1.0, 0.45, 0.42))
    static let warn = Color(light: (0.78, 0.45, 0.08), dark: (1.0, 0.72, 0.32))

    enum Space {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 24
    }

    enum Radius {
        static let sm: CGFloat = 6
        static let md: CGFloat = 10
        static let lg: CGFloat = 14
    }

    static func matchColor(_ match: String?, isDir: Bool) -> Color {
        switch match {
        case "folder": return folder
        case "ext": return matchExt
        case "name": return matchName
        default: return isDir ? folder : muted
        }
    }
}

private extension Color {
    init(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) {
        #if canImport(AppKit) && os(macOS)
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = isDark ? dark : light
            return NSColor(calibratedRed: c.0, green: c.1, blue: c.2, alpha: 1)
        })
        #else
        self.init(uiColor: UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
        #endif
    }
}
