import SwiftUI

struct AppHeaderView: View {
    @EnvironmentObject private var auth: AuthService
    @ObservedObject private var language = AppLanguageController.shared
    @Environment(\.mainTabSelection) private var mainTabSelection
    @Environment(\.shellNavigation) private var shellNavigation

    var homeStyle: Bool = false
    var showsSearchShortcut: Bool = true
    var ambientTone: Color = FilmilaColors.background
    var onMenuTap: () -> Void = {}

    private enum TabIndex {
        static let search = 1
        static let profile = 3
    }

    var body: some View {
        HStack(spacing: homeStyle ? 8 : Spacing.md) {
            Button(action: onMenuTap) {
                HStack(spacing: 7) {
                    Image("FilmilaLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 23, height: 27)
                        .accessibilityHidden(true)
                    FilmilaWordmark(size: homeStyle ? 21 : 22)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(FilmilaColors.textMuted)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .background(FilmilaCinematic.glassFill, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(FilmilaCinematic.glassBorder))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(language.localized("shell_menu_open")))

            Spacer(minLength: 0)

            if showsSearchShortcut {
                headerIconButton(systemName: "magnifyingglass") {
                    mainTabSelection?.wrappedValue = TabIndex.search
                }
                .accessibilityLabel(Text(language.localized("tab_search")))
            }

            if !homeStyle {
                Button {
                    if auth.session != nil {
                        mainTabSelection?.wrappedValue = TabIndex.profile
                    } else {
                        shellNavigation.presentLogin()
                    }
                } label: {
                    headerProfileAvatar
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(language.localized("tab_profile")))
            }
        }
        .padding(.horizontal, homeStyle ? 20 : Spacing.lg)
        .padding(.vertical, Spacing.xs)
        .background(ambientTone.ignoresSafeArea(edges: .top))
        .overlay(alignment: .bottom) {
            Rectangle().fill(FilmilaColors.cardBorder).frame(height: 1)
        }
    }

    private func headerIconButton(systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(FilmilaColors.textPrimary)
                .frame(width: 44, height: 44)
                .background {
                    if homeStyle {
                        Circle().fill(FilmilaCinematic.glassFill)
                            .overlay(Circle().strokeBorder(FilmilaCinematic.glassBorder))
                            .padding(3)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var headerProfileAvatar: some View {
        let trimmedAvatar = auth.displayAvatarURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if auth.session != nil, !trimmedAvatar.isEmpty {
            CachedAsyncImage(url: trimmedAvatar, placeholderSymbol: "person.crop.circle.fill")
                .frame(width: 44, height: 44)
                .clipShape(Circle())
                .overlay(
                    Circle()
                        .strokeBorder(FilmilaColors.cardBorder, lineWidth: 1)
                )
        } else {
            Circle()
                .fill(FilmilaColors.surfaceElevated)
                .frame(width: 44, height: 44)
                .overlay {
                    if auth.session == nil {
                        Image(systemName: "person.crop.circle")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(FilmilaColors.textSecondary)
                    } else {
                        Text(profileInitials)
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(FilmilaColors.cinemaCyan)
                    }
                }
                .overlay(
                    Circle()
                        .stroke(FilmilaColors.cardBorder, lineWidth: 1)
                )
        }
    }

    private var profileInitials: String {
        if let name = auth.profile?.resolvedDisplayName {
            let parts = name.split(separator: " ").map(String.init)
            if parts.count >= 2 {
                return "\(parts[0].prefix(1))\(parts[1].prefix(1))".uppercased()
            }
            return String(name.prefix(2)).uppercased()
        }
        if let email = auth.userEmail?.first {
            return String(email).uppercased()
        }
        return "?"
    }
}

#if DEBUG
#Preview {
    AppHeaderView(onMenuTap: {})
        .environmentObject(PreviewContainer.makeSignedInAuthForPreviews())
        .background(FilmilaColors.background)
        .preferredColorScheme(.dark)
}
#endif
