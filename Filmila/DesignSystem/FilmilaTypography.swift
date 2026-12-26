import SwiftUI

extension Font {
    static let filmilaDisplay = Font.largeTitle.bold()
    static let filmilaDisplayMd = Font.title.bold()
    static func filmilaFilmTitle(_ title: String) -> Font {
        // Retain the native Arabic face for mixed/Arabic titles; serif for Latin film titles.
        let hasArabic = title.unicodeScalars.contains {
            (0x0600...0x08FF).contains($0.value) || (0xFB50...0xFDFF).contains($0.value) || (0xFE70...0xFEFF).contains($0.value)
        }
        return hasArabic ? filmilaDisplayMd : Font.system(.title, design: .serif).bold()
    }
    static let filmilaTitle = Font.title3.weight(.semibold)
    static let filmilaTitleSm = Font.headline
    static let filmilaBody = Font.callout
    static let filmilaBodyMedium = Font.callout.weight(.medium)
    static let filmilaCaption = Font.footnote
    static let filmilaCaptionMd = Font.footnote.weight(.medium)
    static let filmilaLabel = Font.footnote.weight(.semibold)
    static let filmilaPrice = Font.system(.callout, design: .rounded).weight(.semibold)

    static let filmilaIconEmptyState = Font.system(size: 44, weight: .regular)
    static let filmilaIconNotification = Font.system(size: 22, weight: .regular)
    static let filmilaIconHero = Font.system(size: 48, weight: .regular)
    static let filmilaIconDetail = Font.system(size: 32, weight: .regular)
    static let filmilaIconClose = Font.system(size: 28, weight: .medium)
    static let filmilaIconRating = Font.system(size: 18, weight: .medium)
    static let filmilaIconPlaceholder = Font.system(size: 28, weight: .medium)
    static let filmilaAvatarInitial = Font.system(size: 28, weight: .semibold, design: .rounded)
    static let filmilaCapsBadge = Font.caption2.weight(.semibold)
}

/// Localized brand wordmark, with the supplied icon kept separate.
struct FilmilaWordmark: View {
    @Environment(\.locale) private var locale
    var size: CGFloat = 22

    var body: some View {
        Text(verbatim: locale.identifier.hasPrefix("ar") ? "فلميلا" : "Filmila")
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(FilmilaColors.textPrimary)
    }
}
