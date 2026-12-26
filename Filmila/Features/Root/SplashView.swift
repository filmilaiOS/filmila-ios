import SwiftUI

struct SplashView: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var logoOpacity = 0.0

    private let logoWidth: CGFloat = 96

    private var isArabic: Bool {
        locale.identifier.hasPrefix("ar")
    }

    var body: some View {
        ZStack {
            FilmilaColors.splashBackground.ignoresSafeArea()

            RadialGradient(colors: [FilmilaColors.accent.opacity(0.20), .clear], center: .center, startRadius: 8, endRadius: 240)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            LinearGradient(colors: [.clear, FilmilaColors.cinemaBlue.opacity(0.09)], startPoint: .center, endPoint: .bottom)
                .ignoresSafeArea()
                .accessibilityHidden(true)

            VStack(spacing: 20) {
                Capsule()
                    .fill(LinearGradient(colors: [FilmilaColors.cinemaBlue, FilmilaColors.cinemaCyan, FilmilaColors.accent], startPoint: .leading, endPoint: .trailing))
                    .frame(width: 184, height: 4)
                    .accessibilityHidden(true)
                Image("FilmilaLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: logoWidth, height: logoWidth)
                    .padding(12)
                    .background(FilmilaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 24))
                    .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(FilmilaColors.cardBorder))
                    .shadow(color: FilmilaColors.accent.opacity(0.24), radius: 25)
                    .accessibilityHidden(true)

                Text(verbatim: isArabic ? "فلميلا" : "Filmila")
                    .font(.filmilaDisplayMd)
                    .foregroundStyle(FilmilaColors.textPrimary)

                if isArabic {
                    Text(verbatim: "FILMILA")
                        .font(.system(.title2, design: .serif).bold())
                        .tracking(4)
                        .foregroundStyle(FilmilaColors.textPrimary)
                        .accessibilityHidden(true)
                }
                Text(verbatim: isArabic ? "أفلام قصيرة.. تستاهل وقتك." : "Short films worth your time")
                    .font(.filmilaBody)
                    .foregroundStyle(FilmilaColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
                HStack(spacing: 12) {
                    Rectangle().fill(FilmilaColors.cardBorder).frame(width: 32, height: 1)
                    Text(verbatim: "NOW SHOWING")
                        .font(.system(.caption, design: .monospaced).bold())
                        .foregroundStyle(FilmilaColors.accent)
                        .shadow(color: FilmilaColors.accent.opacity(0.65), radius: 5)
                    Rectangle().fill(FilmilaColors.cardBorder).frame(width: 32, height: 1)
                }
                .accessibilityHidden(true)
            }
            .padding(.horizontal, 24)
            .opacity(reduceMotion ? 1 : logoOpacity)
        }
        .onAppear {
            if reduceMotion {
                logoOpacity = 1
            } else {
                withAnimation(.easeOut(duration: 0.8)) {
                    logoOpacity = 1
                }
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
