import SwiftUI

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}

struct FilmilaColors {
    /// V2 cinema palette. Accent is for emphasis; primaryActionFill pairs with light text.
    static let splashBackground = Color(hex: "#0B0B0D")
    static let background = Color(hex: "#0B0B0D")
    static let surface = Color(hex: "#141416")
    static let surfaceElevated = Color(hex: "#18181B")
    static let surfaceBright = Color(hex: "#222226")
    /// Filmila brand accent.
    static let accent = Color(hex: "#FF3047")
    static let accentSubtle = accent.opacity(0.14)
    static let cinemaCyan = Color(hex: "#00D9D5")
    /// Decorative blue only; not a small-text foreground.
    static let cinemaBlue = Color(hex: "#2448FF")
    static let accentBright = cinemaCyan
    static let primaryActionFill = Color(hex: "#D90C2D")
    static let primaryActionForeground = Color(hex: "#F5F3EE")
    static let textInverse = Color(hex: "#09090B")
    static let textPrimary = Color(hex: "#F5F3EE")
    static let textSecondary = Color(white: 0.72)
    static let textMuted = Color(white: 0.60)
    static let success = Color(hex: "#4ADE80")
    static let warning = Color(hex: "#FBBF24")
    static let destructive = Color(hex: "#F87171")

    static let playerChrome = Color.black
    static let overlayScrim = Color.black.opacity(0.50)
    static let networkBannerScrim = Color.black.opacity(0.85)
    static let pageDotInactive = Color.white.opacity(0.35)
    static let heroWatchButtonFill = primaryActionFill
    static let heroWatchButtonForeground = primaryActionForeground
    static let posterBadgeBackdrop = Color.black.opacity(0.62)
    static let shimmerBandLow = Color.white.opacity(0.06)
    static let shimmerBandMid = Color.white.opacity(0.20)
    static let landingGradientBottom = surface
    static let imageFadeScrimStrong = Color.black.opacity(0.82)
    static let imageFadeScrimMedium = Color.black.opacity(0.68)
    static let searchPosterShimmerHighlight = Color.white.opacity(0.10)
    static let cardBorder = Color.white.opacity(0.11)
    static let tabBarBackground = Color(hex: "#101013")
    // Warm editorial paper is used only on article reading screens.
    static let readingPaper = Color(hex: "#F4F1EA")
    static let readingInk = Color(hex: "#18171B")
    static let readingMuted = Color(hex: "#625E59")
    static let readingBorder = Color(hex: "#D8D3C9")
}
