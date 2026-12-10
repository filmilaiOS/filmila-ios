import SwiftUI

struct SplashView: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var logoOpacity = 0.0

    private let logoWidth: CGFloat = 88

    private var isArabic: Bool {
        locale.identifier.hasPrefix("ar")
    }

    var body: some View {
        ZStack {
            FilmilaColors.splashBackground.ignoresSafeArea()

            VStack(spacing: 12) {
                Image("FilmilaLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: logoWidth)
                    .accessibilityHidden(true)

                Text(verbatim: isArabic ? "فلميلا" : "Filmila")
                    .font(.filmilaDisplay)
                    .foregroundStyle(FilmilaColors.textPrimary)

                Text(verbatim: isArabic ? "أفلام قصيرة تستاهل وقتك" : "Short films worth your time")
                    .font(.filmilaBody)
                    .foregroundStyle(FilmilaColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
            }
            .padding(.horizontal, 24)
            .opacity(reduceMotion ? 1 : logoOpacity)
        }
        .onAppear {
            if reduceMotion {
                logoOpacity = 1
            } else {
                withAnimation(.easeOut(duration: 0.55)) {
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
