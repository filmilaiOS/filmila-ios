import SwiftUI

/// The native launch storyboard uses the same centered logo and wordmark.
/// Show meaningful loading immediately, without delaying a completed bootstrap.
struct SplashView: View {
    @Environment(\.locale) private var locale

    private var isArabic: Bool { locale.identifier.hasPrefix("ar") }

    var body: some View {
        ZStack {
            FilmilaColors.splashBackground.ignoresSafeArea()
            VStack(spacing: 12) {
                Image("FilmilaLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 96, height: 96)
                    .accessibilityHidden(true)
                Text("FILMILA")
                    .font(.system(size: 23, weight: .semibold, design: .serif))
                    .tracking(3)
                    .foregroundStyle(FilmilaColors.textPrimary)
                    .accessibilityLabel(isArabic ? "فلميلا" : "Filmila")
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 14) {
                    Capsule()
                        .fill(LinearGradient(colors: [FilmilaColors.cinemaBlue, FilmilaColors.cinemaCyan, FilmilaColors.accent], startPoint: .leading, endPoint: .trailing))
                        .frame(width: 112, height: 3)
                        .accessibilityHidden(true)
                    Text(isArabic ? "أفلام قصيرة.. تستاهل وقتك." : "Short films worth your time.")
                        .font(.filmilaBody)
                        .foregroundStyle(FilmilaColors.textSecondary)
                        .multilineTextAlignment(.center)
                    ProgressView()
                        .tint(FilmilaColors.cinemaCyan)
                        .accessibilityLabel(isArabic ? "جارٍ تجهيز فلميلا" : "Preparing Filmila")
                }
                .frame(width: 280)
                .fixedSize(horizontal: false, vertical: true)
                .alignmentGuide(.bottom) { dimensions in -24 }
            }
        }
    }
}

#if DEBUG
#Preview {
    SplashView()
        .preferredColorScheme(.dark)
}
#endif
