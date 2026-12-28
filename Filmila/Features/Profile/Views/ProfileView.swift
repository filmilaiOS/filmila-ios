import SwiftUI

private enum ProfileActivityTab: String, CaseIterable, Identifiable {
    case history
    case watchlist
    case ratings
    case comments

    var id: String { rawValue }

    var title: String {
        switch self {
        case .history: String(localized: "profile_tab_history")
        case .watchlist: String(localized: "profile_tab_watchlist")
        case .ratings: String(localized: "profile_tab_ratings")
        case .comments: String(localized: "profile_tab_comments")
        }
    }

    var systemImage: String {
        switch self {
        case .history: "clock.fill"
        case .watchlist: "bookmark.fill"
        case .ratings: "star.fill"
        case .comments: "bubble.left.fill"
        }
    }
}

struct ProfileView: View {
    @EnvironmentObject private var auth: AuthService
    @EnvironmentObject private var language: AppLanguageController
    @Environment(\.container) private var container
    @Environment(\.openURL) private var openURL
    @Environment(\.mainTabSelection) private var mainTabSelection
    @State private var showSettings = false

    @State private var selectedTab: ProfileActivityTab = .history
    @State private var historyItems: [ContinueWatchingItem] = []
    @State private var watchlistFilms: [Film] = []
    @State private var isLoadingActivity = false
    @State private var activityFailed = false
    @State private var showSignOutConfirm = false
    @State private var signOutFailed = false
    @State private var isSigningOut = false
    @State private var showDeleteAccountConfirm = false
    @State private var isDeletingAccount = false
    @State private var deleteAccountErrorMessage: String?

    private static let privacyPolicyURL = URL(string: "https://www.filmila.com/privacy-policy")!
    private static let termsOfServiceURL = URL(string: "https://filmila.com/terms")!

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                profileHeaderCard
                activitySection
                preferencesSection
                privacySection
                signOutButton
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, Spacing.xxl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(FilmilaColors.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task(id: auth.session?.user.id) {
            guard let viewerID = auth.session?.user.id else { return }
            if auth.profile?.id != viewerID {
                await auth.refreshProfile()
            }
            guard !Task.isCancelled, auth.session?.user.id == viewerID else { return }
        }
        .refreshable {
            guard let viewerID = auth.session?.user.id else { return }
            await auth.refreshProfile()
            guard !Task.isCancelled, auth.session?.user.id == viewerID else { return }
        }
        .alert(language.localized("profile_sign_out"), isPresented: $showSignOutConfirm) {
            Button(language.localized("common_cancel"), role: .cancel) {}
            Button(language.localized("profile_sign_out"), role: .destructive) {
                Task { await performSignOut() }
            }
        } message: {
            Text(language.localized("profile_sign_out_confirm_message"))
        }
        .alert(language.localized("sign_out_failed"), isPresented: $signOutFailed) {
            Button(language.localized("profile_ok")) {}
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.lg) {
                        HStack(spacing: Spacing.md) {
                            avatar.frame(width: 44, height: 44)
                            Text(resolvedEmail)
                                .font(.system(.footnote, design: .monospaced))
                                .foregroundStyle(FilmilaColors.textPrimary)
                                .environment(\.layoutDirection, .leftToRight)
                                .textSelection(.enabled)
                            Spacer(minLength: 0)
                        }
                        .padding(Spacing.md)
                        .background(FilmilaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(FilmilaColors.cardBorder))
                        accountManagementSection
                    }
                    .padding(Spacing.lg)
                }
                .background(FilmilaColors.background.ignoresSafeArea())
                .navigationTitle(language.localized("profile_account_management"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(language.prefersArabic ? "تم" : "Done") { showSettings = false }
                            .tint(FilmilaColors.textPrimary)
                    }
                }
                .alert(language.localized("profile_delete_account_confirm_title"), isPresented: $showDeleteAccountConfirm) {
                    Button(language.localized("common_cancel"), role: .cancel) {}
                    Button(language.localized("profile_delete_account_confirm_action"), role: .destructive) {
                        Task { await performDeleteAccount() }
                    }
                } message: {
                    Text(language.localized("profile_delete_account_confirm_message"))
                }
                .alert(language.localized("profile_delete_account_error_title"), isPresented: Binding(
                    get: { deleteAccountErrorMessage != nil },
                    set: { if !$0 { deleteAccountErrorMessage = nil } }
                )) {
                    Button(language.localized("profile_ok"), role: .cancel) {
                        deleteAccountErrorMessage = nil
                    }
                } message: {
                    if let deleteAccountErrorMessage {
                        Text(deleteAccountErrorMessage)
                    }
                }
            }
            .environment(\.locale, language.locale)
            .environment(\.layoutDirection, language.layoutDirection)
            .preferredColorScheme(.dark)
        }
        .onChange(of: auth.session?.user.id) { _ in
            showSettings = false
        }
    }

    private var profileHeaderCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(language.localized("profile_my_account"))
                .font(.filmilaDisplayMd)
                .foregroundStyle(FilmilaColors.textPrimary)
                .accessibilityAddTraits(.isHeader)

            HStack(alignment: .center, spacing: 16) {
                NavigationLink {
                    NativeCinemaProfile(startEditing: true)
                        .toolbar(.visible, for: .navigationBar)
                        .toolbar(.hidden, for: .tabBar)
                } label: {
                    avatar.frame(width: 68, height: 68)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "camera.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(FilmilaColors.background)
                                .frame(width: 25, height: 25)
                                .background(FilmilaColors.cinemaCyan, in: Circle())
                                .overlay(Circle().strokeBorder(FilmilaColors.surfaceElevated, lineWidth: 2))
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.localized("profile_edit_photo"))

                VStack(alignment: .leading, spacing: 8) {
                    Text(displayName)
                        .font(.filmilaTitle)
                        .foregroundStyle(FilmilaColors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let roleLabel {
                        Text(roleLabel)
                            .font(.filmilaCaptionMd)
                            .foregroundStyle(FilmilaColors.cinemaCyan)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(FilmilaColors.cinemaCyan.opacity(0.09), in: Capsule())
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(FilmilaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(FilmilaColors.cardBorder, lineWidth: 1)
            }
        }
    }

    private var activitySection: some View {
        accountSection(language.localized("profile_section_activity")) {
            Button {
                mainTabSelection?.wrappedValue = 2
            } label: {
                settingsRowLabel(language.localized("profile_my_library"), icon: "bookmark")
            }
            .buttonStyle(.plain)
            settingsDivider
            Button {
                mainTabSelection?.wrappedValue = 4
            } label: {
                settingsRowLabel(language.localized("community_title"), icon: "person.3")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("profile_community_entry")
            settingsDivider
            NavigationLink {
                NativeCinemaProfile()
                    .toolbar(.visible, for: .navigationBar)
                    .toolbar(.hidden, for: .tabBar)
            } label: {
                settingsRowLabel(language.localized("profile_cinema_profile"), icon: "person.crop.circle")
            }
            .buttonStyle(.plain)
            settingsDivider
            NavigationLink {
                NotificationsView(container: container)
            } label: {
                settingsRowLabel(language.localized("notifications_title"), icon: "bell")
            }
            .buttonStyle(.plain)
        }
    }

    private var preferencesSection: some View {
        accountSection(language.localized("profile_section_preferences")) {
            languageRow
            settingsDivider
            Button {
                showSettings = true
            } label: {
                settingsRowLabel(language.localized("profile_account_management"), icon: "gearshape")
            }
            .buttonStyle(.plain)
        }
    }

    private var privacySection: some View {
        accountSection(language.localized("profile_section_privacy")) {
            settingsButton(language.localized("profile_privacy"), icon: "shield") {
                openURL(Self.privacyPolicyURL)
            }
            settingsDivider
            settingsButton(language.localized("profile_terms"), icon: "doc.text") {
                openURL(Self.termsOfServiceURL)
            }
        }
    }

    private func accountSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.filmilaCaptionMd)
                .foregroundStyle(FilmilaColors.textSecondary)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 2)
            VStack(spacing: 0, content: content)
                .background(FilmilaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 14))
                .overlay {
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(FilmilaColors.cardBorder, lineWidth: 1)
                }
        }
    }

    private var languageRow: some View {
        HStack(spacing: 12) {
            rowIcon("globe")
            Text(language.localized("profile_language"))
                .font(.filmilaBody)
                .foregroundStyle(FilmilaColors.textPrimary)
            Spacer(minLength: 8)
            Picker(language.localized("profile_language"), selection: Binding(
                get: { language.code },
                set: { language.select($0) }
            )) {
                Text(language.localized("profile_lang_english")).tag("en")
                Text(language.localized("profile_lang_arabic")).tag("ar")
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .tint(FilmilaColors.textSecondary)
            .frame(minHeight: 44)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .frame(minHeight: 54)
    }

    private var signOutButton: some View {
        Button {
            showSignOutConfirm = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "rectangle.portrait.and.arrow.right")
                    .font(.system(size: 17, weight: .medium))
                    .accessibilityHidden(true)
                Text(language.localized(isSigningOut ? "auth_feedback_signing_out" : "profile_sign_out"))
                    .font(.filmilaBodyMedium)
                Spacer(minLength: 0)
                if isSigningOut {
                    ProgressView().tint(FilmilaColors.destructive)
                }
            }
            .foregroundStyle(FilmilaColors.destructive)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .background(FilmilaColors.destructive.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(FilmilaColors.destructive.opacity(0.22), lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDeletingAccount || isSigningOut)
    }

    @MainActor
    private func performSignOut() async {
        guard !isSigningOut, !isDeletingAccount else { return }
        isSigningOut = true
        defer { isSigningOut = false }
        do { try await auth.signOut() }
        catch { signOutFailed = true }
    }

    private var activityTabBar: some View {
        HStack(spacing: 4) {
            ForEach([ProfileActivityTab.history, .watchlist]) { tab in
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        selectedTab = tab
                    }
                } label: {
                    Group {
                        if language.prefersArabic {
                            VStack(spacing: 4) {
                                Image(systemName: tab.systemImage)
                                    .font(.system(size: 12, weight: .semibold))
                                Text(tab.title)
                                    .font(.filmilaLabel)
                                    .multilineTextAlignment(.center)
                                    .lineLimit(2)
                            }
                            .padding(.vertical, 8)
                        } else {
                            HStack(spacing: 6) {
                                Image(systemName: tab.systemImage)
                                    .font(.system(size: 12, weight: .semibold))
                                Text(tab.title)
                                    .font(.filmilaCaptionMd)
                                    .lineLimit(1)
                            }
                            .padding(.vertical, 10)
                        }
                    }
                    .foregroundStyle(selectedTab == tab ? FilmilaColors.textInverse : FilmilaColors.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
                    .background(
                        Group {
                            if selectedTab == tab {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(FilmilaColors.accent)
                            }
                        }
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(FilmilaColors.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private var activityContent: some View {
        if isLoadingActivity {
            ProgressView()
                .tint(FilmilaColors.accent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Spacing.xl)
        } else {
            if activityFailed {
                Button(language.localized("home_retry")) { Task { await loadActivityData() } }
                    .frame(minHeight: 44)
            } else {
                activityResults
            }
        }
    }

    @ViewBuilder
    private var activityResults: some View {
        switch selectedTab {
        case .history:
            historyList
        case .watchlist:
            watchlistList
        case .ratings:
            profileEmptyState(
                icon: "star",
                message: language.localized("profile_ratings_empty")
            )
        case .comments:
            profileEmptyState(
                icon: "bubble.left",
                message: language.localized("profile_comments_empty")
            )
        }
    }

    @ViewBuilder
    private var historyList: some View {
        if historyItems.isEmpty {
            profileEmptyState(icon: "clock", message: language.localized("profile_history_empty"))
        } else {
            VStack(spacing: Spacing.sm) {
                ForEach(historyItems) { item in
                    NavigationLink {
                        FilmDetailView(filmId: item.film.id, container: container)
                    } label: {
                        ProfileHistoryRow(item: item)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var watchlistList: some View {
        if watchlistFilms.isEmpty {
            profileEmptyState(icon: "bookmark", message: language.localized("library_empty_watchlist_subtitle"))
        } else {
            VStack(spacing: Spacing.sm) {
                ForEach(watchlistFilms.prefix(10)) { film in
                    NavigationLink {
                        FilmDetailView(filmId: film.id, container: container)
                    } label: {
                        SearchResultRowCard(film: film)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func profileEmptyState(icon: String, message: String) -> some View {
        VStack(spacing: Spacing.sm) {
            Image(systemName: icon)
                .font(.system(size: 28, weight: .regular))
                .foregroundStyle(FilmilaColors.textMuted)
            Text(message)
                .font(.filmilaBody)
                .foregroundStyle(FilmilaColors.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.xl)
    }

    private var communityEntrySection: some View {
        Button {
            mainTabSelection?.wrappedValue = 4
        } label: {
            HStack(spacing: Spacing.md) {
                Image(systemName: "person.3.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(FilmilaColors.textPrimary)
                    .frame(width: 52, height: 52)
                    .background(FilmilaColors.surfaceElevated)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(alignment: .leading, spacing: 5) {
                    Text(language.localized("community_title"))
                        .font(.filmilaBodyMedium)
                        .foregroundStyle(FilmilaColors.textPrimary)
                    Text(language.localized("community_header_subtitle"))
                        .font(.filmilaCaption)
                        .foregroundStyle(FilmilaColors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.forward")
                    .font(.filmilaCapsBadge)
                    .foregroundStyle(FilmilaColors.textMuted)
            }
            .padding(Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(FilmilaColors.surface)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(FilmilaColors.cardBorder, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("profile_community_entry")
    }

    private var accountManagementSection: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            PushPreferences()
            settingsCard
        }
        .padding(.top, Spacing.sm)
    }

    private var displayName: String {
        if let name = auth.profile?.resolvedDisplayName {
            return name
        }
        if let email = resolvedEmailIfAvailable {
            return emailDisplayName(from: email)
        }
        return language.localized("profile_name_unknown")
    }

    private var roleLabel: String? {
        switch auth.profile?.normalizedRole {
        case "FILMMAKER":
            return language.localized("profile_role_filmmaker")
        case "VIEWER":
            return language.localized("profile_role_viewer")
        case "ADMIN":
            return language.localized("profile_role_admin")
        default:
            return nil
        }
    }

    private var resolvedEmail: String {
        resolvedEmailIfAvailable ?? language.localized("profile_email_placeholder")
    }

    private var resolvedEmailIfAvailable: String? {
        let candidates = [auth.profile?.email, auth.userEmail]
        for candidate in candidates {
            let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }

    private func emailDisplayName(from email: String) -> String {
        let local = email.split(separator: "@").first.map(String.init) ?? email
        return local.replacingOccurrences(of: ".", with: " ").capitalized
    }

    private var avatar: some View {
        let trimmedAvatar = auth.displayAvatarURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Group {
            if !trimmedAvatar.isEmpty {
                CachedAsyncImage(url: trimmedAvatar, placeholderSymbol: "person.crop.circle.fill")
                    .clipShape(Circle())
            } else {
                Circle()
                    .fill(FilmilaColors.surfaceElevated)
                    .overlay {
                        Text(initials)
                            .font(.filmilaAvatarInitial)
                            .foregroundStyle(FilmilaColors.cinemaCyan)
                    }
            }
        }
        .overlay {
            Circle()
                .stroke(FilmilaColors.cardBorder, lineWidth: 1.5)
        }
    }

    private var initials: String {
        if let name = auth.profile?.resolvedDisplayName {
            let parts = name.split(separator: " ").map(String.init)
            if parts.count >= 2 {
                return "\(parts[0].prefix(1))\(parts[1].prefix(1))".uppercased()
            }
            return String(name.prefix(2)).uppercased()
        }
        if let email = resolvedEmailIfAvailable, let ch = email.first {
            return String(ch).uppercased()
        }
        return "?"
    }

    private var settingsCard: some View {
        VStack(spacing: 0) {
            NavigationLink {
                BlockedUsersView()
            } label: {
                settingsRowLabel(language.localized("safety_blocked_users"), icon: "nosign")
            }

            settingsDivider

            Button {
                showDeleteAccountConfirm = true
            } label: {
                HStack {
                    Image(systemName: "trash")
                        .foregroundStyle(FilmilaColors.destructive)
                        .accessibilityHidden(true)
                    Text(language.localized("profile_delete_account"))
                        .font(.filmilaBodyMedium)
                        .foregroundStyle(FilmilaColors.destructive)
                    Spacer()
                    if isDeletingAccount {
                        ProgressView().tint(FilmilaColors.accent)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, Spacing.md)
                .padding(.vertical, Spacing.md)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isDeletingAccount || isSigningOut)


        }
        .background(FilmilaColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(FilmilaColors.cardBorder, lineWidth: 1)
        )
    }

    private var settingsDivider: some View {
        Rectangle()
            .fill(FilmilaColors.cardBorder)
            .frame(height: 1)
            .padding(.horizontal, 14)
            .accessibilityHidden(true)
    }

    private func rowIcon(_ icon: String) -> some View {
        let tint = icon == "bell" ? FilmilaColors.cinemaCyan : FilmilaColors.textSecondary
        return Image(systemName: icon)
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 32, height: 32)
            .background(FilmilaColors.surfaceBright, in: RoundedRectangle(cornerRadius: 9))
            .accessibilityHidden(true)
    }

    private func settingsRowLabel(_ title: String, icon: String? = nil) -> some View {
        HStack(spacing: 12) {
            if let icon {
                rowIcon(icon)
            }
            Text(title)
                .font(.filmilaBody)
                .foregroundStyle(FilmilaColors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Image(systemName: "chevron.forward")
                .font(.filmilaCapsBadge)
                .foregroundStyle(FilmilaColors.textMuted)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func settingsButton(_ title: String, icon: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            settingsRowLabel(title, icon: icon)
        }
        .buttonStyle(.plain)
    }

    private func loadActivityData() async {
        isLoadingActivity = true
        defer { isLoadingActivity = false }

        do {
            if selectedTab == .watchlist {
                watchlistFilms = try await container.filmsRepo.fetchWatchlist()
            } else {
                let rows = try await container.progressRepo.fetchContinueWatching().filter { !$0.isCompleted }
                let films = rows.isEmpty ? [] : try await container.filmsRepo.fetchFilms(byIds: rows.map(\.filmId))
                let index = Dictionary(films.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                historyItems = rows.compactMap { row in
                    index[row.filmId].map { ContinueWatchingItem(film: $0, progress: row) }
                }
            }
            activityFailed = false
        } catch { activityFailed = true }
    }

    private func performDeleteAccount() async {
        guard !isDeletingAccount else { return }
        isDeletingAccount = true
        defer { isDeletingAccount = false }
        do {
            try await auth.deleteAccount()
        } catch {
            deleteAccountErrorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

private struct ProfileHistoryRow: View {
    @EnvironmentObject private var language: AppLanguageController
    let item: ContinueWatchingItem

    private var progressLabel: String {
        guard let duration = item.film.duration, duration > 0 else {
            return language.localized("profile_history_watched")
        }
        let watchedMinutes = item.progress.progressSeconds / 60
        let totalMinutes = duration / 60
        return String(format: language.localized("profile_history_progress_format"), watchedMinutes, totalMinutes)
    }

    var body: some View {
        HStack(spacing: Spacing.md) {
            CachedAsyncImage(url: item.film.thumbnailUrl)
                .frame(width: FilmListingPosterMetrics.rowWidth, height: FilmListingPosterMetrics.rowHeight)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(item.film.displayTitle)
                    .font(.filmilaBodyMedium)
                    .foregroundStyle(FilmilaColors.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(progressLabel)
                    .font(.filmilaCaption)
                    .foregroundStyle(FilmilaColors.textSecondary)
                if let duration = item.film.duration, duration > 0 {
                    ProgressView(value: min(1, max(0, Double(item.progress.progressSeconds) / Double(duration))))
                        .tint(FilmilaColors.textPrimary)
                }
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.forward")
                .font(.filmilaCapsBadge)
                .foregroundStyle(FilmilaColors.textMuted)
        }
        .padding(Spacing.md)
        .background(FilmilaColors.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

#if DEBUG
#Preview {
    let container = PreviewContainer()
    NavigationStack {
        ProfileView()
    }
    .environment(\.container, container)
        .environmentObject(PreviewContainer.makeSignedInAuthForPreviews())
        .environmentObject(AppLanguageController.shared)
    .preferredColorScheme(.dark)
}
#endif
