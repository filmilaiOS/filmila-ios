import SwiftUI

struct NotificationsView: View {
    @StateObject private var vm: NotificationsViewModel
    @EnvironmentObject private var auth: AuthService
    @EnvironmentObject private var language: AppLanguageController

    init(container: AppContainer) {
        _vm = StateObject(wrappedValue: NotificationsViewModel(container: container))
    }

    private var relativeFormatter: RelativeDateTimeFormatter {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        f.locale = language.locale
        return f
    }

    var body: some View {
        Group {
            if vm.isLoading && vm.items.isEmpty {
                ProgressView()
                    .tint(FilmilaColors.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if vm.items.isEmpty && vm.errorMessage == nil {
                emptyState
            } else {
                List {
                    ForEach(vm.items) { item in
                        Group {
                            if item.isRead {
                                notificationRow(item)
                            } else {
                                Button {
                                    Task { await vm.markRead(item) }
                                } label: {
                                    notificationRow(item)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .listRowBackground(FilmilaColors.surfaceElevated)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .background(FilmilaColors.background.ignoresSafeArea())
        .safeAreaInset(edge: .top) {
            if let message = vm.errorMessage {
                VStack {
                    Text(message).multilineTextAlignment(.center)
                    Button(language.localized("home_retry")) { Task { await vm.load() } }
                        .frame(minHeight: 44)
                }
            }
        }
        .refreshable { await vm.load() }
        .navigationTitle(language.localized("notifications_title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .task(id: auth.session?.user.id) {
            await vm.load()
        }
    }

    private var emptyState: some View {
        VStack(spacing: Spacing.md) {
            Image(systemName: "bell")
                .font(.filmilaIconDetail)
                .foregroundStyle(FilmilaColors.accent)
                .frame(width: 72, height: 72)
                .background(FilmilaColors.cinemaBlue.opacity(0.16), in: RoundedRectangle(cornerRadius: 18))
            Text(language.localized("notifications_empty"))
                .font(.filmilaBody)
                .foregroundStyle(FilmilaColors.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Spacing.lg)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func notificationRow(_ item: InboxNotification) -> some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            Image(systemName: item.iconName ?? "bell.fill")
                .font(.filmilaIconNotification)
                .foregroundStyle(FilmilaColors.cinemaCyan)
                .frame(width: 36, height: 36)
                .background(FilmilaColors.cinemaBlue.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(FilmilaColors.cinemaBlue.opacity(0.20)))

            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(item.title)
                    .font(.filmilaTitleSm)
                    .foregroundStyle(FilmilaColors.textPrimary)
                    .multilineTextAlignment(.leading)

                if let body = item.body, !body.isEmpty {
                    Text(body)
                        .font(.filmilaCaption)
                        .foregroundStyle(FilmilaColors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(relativeFormatter.localizedString(for: item.createdAt, relativeTo: Date()))
                    .font(.filmilaLabel)
                    .foregroundStyle(FilmilaColors.textMuted)

                if !item.isRead {
                    Text(language.localized("notifications_mark_read"))
                        .font(.filmilaCaptionMd)
                        .foregroundStyle(FilmilaColors.cinemaCyan)
                }
            }

            Spacer(minLength: 0)

            if !item.isRead {
                Circle()
                    .fill(FilmilaColors.accent)
                    .frame(width: 8, height: 8)
                    .padding(.top, 6)
            }
        }
        .padding(.vertical, Spacing.sm)
        .contentShape(Rectangle())
    }
}

#if DEBUG
#Preview {
    NavigationStack {
        NotificationsView(container: PreviewContainer())
    }
    .environment(\.container, PreviewContainer())
    .environmentObject(PreviewContainer.makeSignedInAuthForPreviews())
    .environmentObject(AppLanguageController.shared)
    .preferredColorScheme(.dark)
}
#endif
