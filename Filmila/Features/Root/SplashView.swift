import SwiftUI

/// A static, bilingual brand lockup while the real session bootstrap runs.
/// RootView removes this view as soon as restoration completes.
struct SplashView: View {
    @ObservedObject private var language = AppLanguageController.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showsLoading = false

    private let logoSize: CGFloat = 104
    // Keep the logo in the same position as the native launch storyboard.
    private let logoCenterOffset: CGFloat = 76

    var body: some View {
        GeometryReader { geometry in
            if geometry.size.height < 500 || typeSize.isAccessibilitySize {
                ScrollView {
                    VStack(spacing: 24) {
                        brandMark(size: 84)
                        brandText
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 24)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                }
            } else {
                VStack(spacing: 24) {
                    brandMark(size: logoSize)
                    brandText
                }
                .padding(.horizontal, 24)
                .padding(.top, max(0, geometry.size.height / 2 - logoCenterOffset - logoSize / 2))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .task {
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard !Task.isCancelled else { return }
            showsLoading = true
        }
        .background {
            FilmilaColors.splashBackground
                .overlay {
                    // A restrained, static pool of cinema light; nothing animates.
                    RadialGradient(
                        colors: [FilmilaColors.accent.opacity(0.12), FilmilaColors.splashBackground],
                        center: UnitPoint(x: 0.5, y: 0.39),
                        startRadius: 0,
                        endRadius: 230
                    )
                }
                .ignoresSafeArea()
        }
    }

    private func brandMark(size: CGFloat) -> some View {
        Image("FilmilaLogo")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private var brandText: some View {
        VStack(spacing: 20) {
            VStack(spacing: 4) {
                Text(verbatim: "فلميلا")
                    .font(.system(.largeTitle, design: .default).weight(.bold))
                Text(verbatim: "Filmila")
                    .font(.system(.title, design: .default).weight(.bold))
                    .environment(\.layoutDirection, .leftToRight)
            }
            .foregroundStyle(FilmilaColors.textPrimary)
            .shadow(color: FilmilaColors.textPrimary.opacity(0.38), radius: 5, x: 0, y: 0)
            .accessibilityAddTraits(.isHeader)

            Text(language.localized("splash_tagline"))
                .font(.filmilaBody)
                .foregroundStyle(FilmilaColors.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            ProgressView()
                .tint(FilmilaColors.cinemaCyan)
                .opacity(showsLoading ? 1 : 0)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: 340)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(language.localized("splash_preparing")))
    }
}

#if DEBUG
#Preview("Default layout") {
    SplashView()
        .preferredColorScheme(.dark)
}

#Preview("Accessibility size") {
    SplashView()
        .environment(\.dynamicTypeSize, .accessibility3)
        .preferredColorScheme(.dark)
}
#endif
