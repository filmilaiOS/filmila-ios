import SwiftUI
import UIKit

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
    /// Quiet cinema palette: warm charcoal, ivory type, and restrained Filmila red.
    static let splashBackground = Color(hex: "#0B0B0D")
    static let background = Color(hex: "#101012")
    static let surface = Color(hex: "#18181A")
    static let surfaceElevated = Color(hex: "#202022")
    static let surfaceBright = Color(hex: "#29292C")
    /// Filmila brand accent.
    static let accent = Color(hex: "#FF3047")
    static let accentSubtle = accent.opacity(0.14)
    static let cinemaCyan = Color(hex: "#B8D1C9")
    /// Muted decorative slate; not a small-text foreground.
    static let cinemaBlue = Color(hex: "#6E7987")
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
    static let tabBarBackground = Color(hex: "#141416")
    // Warm editorial paper is used only on article reading screens.
    static let readingPaper = Color(hex: "#F4F1EA")
    static let readingInk = Color(hex: "#18171B")
    static let readingMuted = Color(hex: "#625E59")
    static let readingBorder = Color(hex: "#D8D3C9")
}

// Filmila Cinematic UI: artwork-derived, bounded dark tones for decorative chrome.
// Sample the already decoded poster; never download an image for color alone.
enum FilmilaCinematic {
    static let glassFill = Color.white.opacity(0.075)
    static let glassBorder = Color.white.opacity(0.16)
    static var actionGradient: LinearGradient {
        LinearGradient(colors: [Color(hex: "#E81939"), FilmilaColors.primaryActionFill, Color(hex: "#BF0928")],
                       startPoint: .top, endPoint: .bottom)
    }

    static func artworkTone(_ image: UIImage) -> Color {
        guard let cgImage = image.cgImage else { return FilmilaColors.background }
        let side = 12
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side,
                                          bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                              CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: CGFloat(side), height: CGFloat(side)))
            return true
        }
        guard drawn else { return FilmilaColors.background }
        var r = 0.0, g = 0.0, b = 0.0, total = 0.0
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let channels = [Double(bytes[i]), Double(bytes[i + 1]), Double(bytes[i + 2])]
            let high = channels.max() ?? 0, low = channels.min() ?? 0
            // Avoid transparent pixels and let chromatic, midtone pixels drive the ambience.
            guard bytes[i + 3] > 200, high > 24, low < 225 else { continue }
            let weight = 0.15 + (high - low) / 255
            r += channels[0] * weight
            g += channels[1] * weight
            b += channels[2] * weight
            total += weight
        }
        guard total > 0 else { return FilmilaColors.background }
        let peak = max(r, max(g, b))
        guard peak > 0 else { return FilmilaColors.background }
        // Hard upper bound of 0.20 per channel keeps ivory text legible.
        return Color(red: 0.06 + 0.14 * r / peak,
                     green: 0.06 + 0.14 * g / peak,
                     blue: 0.06 + 0.14 * b / peak)
    }
}

struct CinematicTonePreference: PreferenceKey {
    static let defaultValue = FilmilaColors.background
    static func reduce(value: inout Color, nextValue: () -> Color) {
        value = nextValue()
    }
}
