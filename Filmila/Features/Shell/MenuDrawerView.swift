import SwiftUI

struct MenuDrawerView: View {
    @EnvironmentObject private var auth: AuthService
    @ObservedObject private var language = AppLanguageController.shared
    @Environment(\.shellNavigation) private var shellNavigation

    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Spacing.sm) {
                Image("FilmilaLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 24, height: 28)
                    .accessibilityHidden(true)
                FilmilaWordmark(size: 20)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(FilmilaColors.textSecondary)
                        .frame(width: 44, height: 44)
                        .background(FilmilaColors.surfaceElevated, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(language.localized("shell_menu_close")))
            }
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.md)

            Divider().overlay(FilmilaColors.cardBorder)
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    if auth.session == nil {
                        authButtons
                        GuestLanguagePicker()
                    }

                    browseSection

                    if auth.session != nil {
                        drawerLink(language.localized("tab_profile"), icon: "person.crop.circle") {
                            shellNavigation.navigateBrowse(.profile)
                        }
                    }

                    if showsSubmissionStatus {
                        submissionStatus
                    }
                }
                .padding(.horizontal, Spacing.md)
                .padding(.vertical, Spacing.lg)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(FilmilaColors.surface)
    }

    private var authButtons: some View {
        Button {
            onClose()
            shellNavigation.presentLogin()
        } label: {
            Text(language.localized("auth_sign_in"))
                .font(.filmilaBodyMedium)
        }
        .buttonStyle(FilmilaWhiteButtonStyle())
    }

    private var browseSection: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(language.localized("shell_browse_heading"))
                .font(.filmilaLabel)
                .foregroundStyle(FilmilaColors.textMuted)
                .padding(.horizontal, Spacing.sm)
                .padding(.bottom, Spacing.sm)
                .accessibilityAddTraits(.isHeader)

            drawerLink(language.localized("shell_browse_films"), icon: "film") {
                shellNavigation.navigateBrowse(.films)
            }
            drawerLink(language.localized("shell_browse_genres"), icon: "square.grid.2x2") {
                shellNavigation.navigateBrowse(.genres)
            }
            drawerLink(language.localized("tab_watchlist"), icon: "bookmark") {
                shellNavigation.navigateBrowse(.myList)
            }
#if DEBUG
            drawerLink(language.localized("tab_community"), icon: "rectangle.on.rectangle") {
                shellNavigation.navigateBrowse(.community)
            }
#endif
        }
    }

    private var showsSubmissionStatus: Bool {
#if DEBUG
        true
#else
        auth.profile?.normalizedRole == "FILMMAKER"
#endif
    }

    // Informational, intentionally not a button: no submission URL may open.
    private var submissionStatus: some View {
        HStack(alignment: .top, spacing: Spacing.sm) {
            Image(systemName: "pause.circle")
                .font(.title3)
                .foregroundStyle(FilmilaColors.textSecondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(language.localized("shell_submission_paused_title"))
                    .font(.filmilaBodyMedium)
                    .foregroundStyle(FilmilaColors.textPrimary)
                Text(language.localized("shell_submission_paused_body"))
                    .font(.filmilaCaption)
                    .foregroundStyle(FilmilaColors.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(Spacing.md)
        .background(FilmilaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(FilmilaColors.cardBorder))
        .accessibilityElement(children: .combine)
    }

    private func drawerLink(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button {
            onClose()
            action()
        } label: {
            HStack(spacing: Spacing.md) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(FilmilaColors.textSecondary)
                    .frame(width: 25)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.filmilaBodyMedium)
                    .foregroundStyle(FilmilaColors.textPrimary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(FilmilaColors.textMuted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Spacing.sm)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

#if DEBUG
#Preview {
    MenuDrawerView(onClose: {})
        .frame(width: 320)
        .environmentObject(PreviewContainer.makeSignedInAuthForPreviews())
        .environment(\.shellNavigation, ShellNavigationActions())
        .preferredColorScheme(.dark)
}
#endif
