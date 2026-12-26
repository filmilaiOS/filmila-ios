import SwiftUI

struct BlockedUsersView: View {
    @EnvironmentObject private var auth: AuthService
    @State private var pendingUnblock: ForumBlockedUser?
    @State private var loadedViewer: UUID?
    @State private var updating = false
    @State private var users: [ForumBlockedUser] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if isLoading {
                ProgressView().tint(FilmilaColors.accent)
            } else if errorMessage != nil && users.isEmpty {
                VStack(spacing: Spacing.md) {
                    Text(String(localized: "safety_title"))
                        .foregroundStyle(FilmilaColors.textSecondary)
                    Button {
                        Task { await loadUsers() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .tint(FilmilaColors.accent)
                }
            } else if users.isEmpty {
                Text(String(localized: "safety_no_blocked"))
                    .foregroundStyle(FilmilaColors.textSecondary)
            } else {
                List {
                    ForEach(users) { user in
                        HStack {
                            Text(user.displayName)
                            Spacer()
                            Button(String(localized: "safety_unblock")) {
                                pendingUnblock = user
                            }
                            .foregroundStyle(FilmilaColors.accent)
                            .buttonStyle(.borderless)
                            .disabled(updating || loadedViewer != auth.session?.user.id)
                        }
                        .listRowBackground(FilmilaColors.surface)
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(FilmilaColors.background.ignoresSafeArea())
        .navigationTitle(String(localized: "safety_blocked_users"))
        .toolbar(.visible, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .task(id: auth.session?.user.id) { await loadUsers() }
        .confirmationDialog(
            AppLanguage.prefersArabic ? "إلغاء الحظر في المجتمع بالكامل؟" : "Unblock across the entire community?",
            isPresented: Binding(get: { pendingUnblock != nil }, set: { if !$0 { pendingUnblock = nil } }),
            titleVisibility: .visible,
            presenting: pendingUnblock
        ) { user in
            Button(String(localized: "safety_unblock"), role: .destructive) {
                Task { await unblock(user) }
            }
            Button(String(localized: "common_cancel"), role: .cancel) {}
        }
        .alert(String(localized: "safety_title"), isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button(String(localized: "profile_ok"), role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
    }

    @MainActor
    private func unblock(_ user: ForumBlockedUser) async {
        guard !updating, let viewer = loadedViewer, viewer == auth.session?.user.id else { return }
        updating = true
        defer { updating = false }
        do {
            try await ForumSafetyService.shared.unblock(user.id, expectedViewer: viewer)
            guard viewer == auth.session?.user.id else { return }
            await loadUsers()
        } catch {
            guard viewer == auth.session?.user.id else { return }
            await loadUsers()
            errorMessage = AppLanguage.prefersArabic ? "تعذر إتمام إلغاء الحظر. راجع القائمة وحاول مجددًا." : "Could not complete unblocking. Check the list and retry."
        }
    }

    @MainActor
    private func loadUsers() async {
        users = []; loadedViewer = nil; pendingUnblock = nil
        guard let viewer = auth.session?.user.id else { isLoading = false; return }
        isLoading = true
        errorMessage = nil
        defer { if viewer == auth.session?.user.id { isLoading = false } }
        do {
            let result = try await ForumSafetyService.shared.blockedUsers()
            guard !Task.isCancelled, viewer == auth.session?.user.id else { return }
            users = result; loadedViewer = viewer
        } catch {
            guard !Task.isCancelled, viewer == auth.session?.user.id else { return }
            errorMessage = String(localized: "auth_error_request_failed")
        }
    }
}
