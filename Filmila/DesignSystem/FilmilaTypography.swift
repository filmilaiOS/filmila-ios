import SwiftUI

extension Font {
    static let filmilaDisplay = Font.system(size: 32, weight: .bold, design: .default)
    static let filmilaDisplayMd = Font.system(size: 28, weight: .bold, design: .default)
    static let filmilaTitle = Font.system(size: 20, weight: .semibold, design: .default)
    static let filmilaTitleSm = Font.system(size: 17, weight: .semibold, design: .default)
    static let filmilaBody = Font.system(size: 16, weight: .regular, design: .default)
    static let filmilaBodyMedium = Font.system(size: 16, weight: .medium, design: .default)
    static let filmilaCaption = Font.system(size: 13, weight: .regular, design: .default)
    static let filmilaCaptionMd = Font.system(size: 13, weight: .medium, design: .default)
    static let filmilaLabel = Font.system(size: 13, weight: .semibold, design: .default)
    static let filmilaPrice = Font.system(size: 16, weight: .semibold, design: .rounded)

    static let filmilaIconEmptyState = Font.system(size: 44, weight: .regular)
    static let filmilaIconNotification = Font.system(size: 22, weight: .regular)
    static let filmilaIconHero = Font.system(size: 48, weight: .regular)
    static let filmilaIconDetail = Font.system(size: 32, weight: .regular)
    static let filmilaIconClose = Font.system(size: 28, weight: .medium)
    static let filmilaIconRating = Font.system(size: 18, weight: .medium)
    static let filmilaIconPlaceholder = Font.system(size: 28, weight: .medium)
    static let filmilaAvatarInitial = Font.system(size: 28, weight: .semibold, design: .rounded)
    static let filmilaCapsBadge = Font.system(size: 11, weight: .semibold)
}

/// Brand mark locked to LTR.
struct FilmilaWordmark: View {
    var size: CGFloat = 22

    var body: some View {
        HStack(spacing: 0) {
            Text("Filmila")
        }
        .font(.system(size: size, weight: .bold))
        .foregroundStyle(FilmilaColors.textPrimary)
        .environment(\.layoutDirection, .leftToRight)
        .flipsForRightToLeftLayoutDirection(false)
    }
}
