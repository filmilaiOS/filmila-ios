import SwiftUI

/// Match the native launch screen's centered mark, then show real bootstrap status.
/// This view is removed immediately when session restoration completes.
struct SplashView: View {
    @ObservedObject private var language = AppLanguageController.shared
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GeometryReader { geometry in
            if geometry.size.height < 500 || typeSize.isAccessibilitySize {
                ScrollView {
                    VStack(spacing: Spacing.xl) {
                        brandMark(size: 84)
                        loadingStatus
                    }
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                    .padding(.horizontal, Spacing.lg)
                }
            } else {
                ZStack {
                    brandMark(size: 104)
                    VStack {
                        Spacer(minLength: 0)
                        loadingStatus
                            .padding(.bottom, min(geometry.size.height * 0.09, 72))
                    }
                    .padding(.horizontal, Spacing.lg)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(FilmilaColors.splashBackground.ignoresSafeArea())
    }

    private func brandMark(size: CGFloat) -> some View {
        Image("FilmilaLogo")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private var loadingStatus: some View {
        VStack(spacing: Spacing.md) {
            FilmilaWordmark(size: 28)
                .accessibilityAddTraits(.isHeader)
            Text(language.localized("splash_tagline"))
                .font(.filmilaBody)
                .foregroundStyle(FilmilaColors.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            ProgressView()
                .tint(FilmilaColors.cinemaCyan)
                .accessibilityLabel(language.localized("splash_preparing"))
        }
        .frame(maxWidth: 300)
    }
}

#if DEBUG
#Preview {
    SplashView()
        .preferredColorScheme(.dark)
}
#endif
