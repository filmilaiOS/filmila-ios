import SwiftUI

struct FilmDetailView: View {
    private let container: AppContainer

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var networkMonitor: NetworkMonitor
    @EnvironmentObject private var auth: AuthService
    @Environment(\.shellNavigation) private var shellNavigation
    @StateObject private var vm: FilmDetailViewModel
    @State private var commentDraft = ""
    @State private var playbackFilm: Film?
    @State private var userStarBinding: Int = 0
    @State private var showRatingSheet = false
    @State private var commentPendingDeletion: UUID?

    init(filmId: Int, container: AppContainer) {
        self.container = container
        _vm = StateObject(wrappedValue: FilmDetailViewModel(filmId: filmId, container: container))
    }

    var body: some View {
        Group {
            if let film = vm.film {
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.lg) {
                        FilmHeroView(
                            film: film,
                            container: container,
                            averageRating: vm.averageRating,
                            ratingCount: vm.ratingCount,
                            filmmaker: vm.filmmakerProfile,
                            showsDirector: false
                        )
                        actionButtons(film: film)
                        if let message = vm.errorMessage {
                            Text(message)
                                .font(.filmilaCaption)
                                .foregroundStyle(FilmilaColors.destructive)
                                .padding(.horizontal, Spacing.lg)
                        }
                        descriptionSection(film: film)
                        if let filmmaker = vm.filmmakerProfile {
                            FilmHeroView(film: film, container: container).directorSection(filmmaker)
                        }
                        Divider().padding(.horizontal, Spacing.lg)
                        ratingReviewsSection
                        commentsSection
                    }
                    .padding(.bottom, Spacing.xxl)
                }
                .background(FilmilaColors.background.ignoresSafeArea())
                .fullScreenCover(item: $playbackFilm) { film in
                    PlayerContainerView(film: film, container: container, networkMonitor: networkMonitor)
                }
                .sheet(isPresented: $showRatingSheet, onDismiss: {
                    vm.clearRatingFeedbackMessage()
                }) {
                    ratingSheet
                }
                .alert(String(localized: "community_delete_comment_confirm"), isPresented: Binding(
                    get: { commentPendingDeletion != nil },
                    set: { if !$0 { commentPendingDeletion = nil } }
                )) {
                    Button(String(localized: "common_cancel"), role: .cancel) { commentPendingDeletion = nil }
                    Button(String(localized: "detail_comment_delete"), role: .destructive) {
                        guard let id = commentPendingDeletion else { return }
                        commentPendingDeletion = nil
                        Task { await vm.deleteComment(id: id) }
                    }
                } message: {
                    Text(String(localized: "detail_comment_delete_warning"))
                }
                .onChange(of: scenePhase) { newPhase in
                    guard newPhase == .active else { return }
                    Task { await vm.checkAccess() }
                }
                .onReceive(vm.$userRating) { value in
                    userStarBinding = value ?? 0
                }
                .onAppear {
                    userStarBinding = vm.userRating ?? 0
                }
            } else if vm.isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .tint(FilmilaColors.accent)
            } else {
                VStack(spacing: Spacing.md) {
                    Image(systemName: "film")
                        .font(.filmilaIconHero)
                        .foregroundStyle(FilmilaColors.textMuted)
                    Text(String(localized: "detail_unavailable_title"))
                        .font(.filmilaTitleSm)
                        .foregroundStyle(FilmilaColors.textPrimary)
                    Button(String(localized: "home_retry")) {
                        Task { await vm.load(viewer: auth.session?.user.id) }
                    }
                    Text(vm.errorMessage ?? String(localized: "detail_unavailable_body"))
                        .font(.filmilaBody)
                        .foregroundStyle(FilmilaColors.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Spacing.lg)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(FilmilaColors.background.ignoresSafeArea())
        .navigationTitle(vm.film?.displayTitle ?? String(localized: "detail_title"))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: auth.session?.user.id) { viewer in
            if viewer == nil { commentDraft = "" }
        }
        .task(id: auth.session?.user.id) {
            await vm.load(viewer: auth.session?.user.id)
        }
    }

    @ViewBuilder
    private func actionButtons(film: Film) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            let canWatch = vm.accessState == .free || (vm.accessState == .purchased && vm.viewerID == auth.session?.user.id)
            if canWatch {
                Button {
                    playbackFilm = film
                } label: {
                    Label(String(localized: "home_watch_now"), systemImage: "play.fill")
                        .font(.filmilaBodyMedium)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .foregroundStyle(FilmilaColors.background)
                        .background(FilmilaColors.textPrimary, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(vm.accessState == .checking)
            } else if vm.accessState == .checking || vm.viewerID != auth.session?.user.id {
                ProgressView(String(localized: "access_checking")).frame(minHeight: 48)
            } else if vm.accessState == .verificationFailed {
                Text(String(localized: "access_failed"))
                Button(String(localized: "home_retry")) { Task { await vm.checkAccess() } }
                    .buttonStyle(FilmilaSecondaryButtonStyle())
            } else if !film.isFree {
                lockedAccessCard
            }

            HStack(alignment: .top, spacing: Spacing.sm) {
                Button {
                    guard auth.session != nil else { shellNavigation.presentLogin(); return }
                    Task { await vm.toggleWatchlist() }
                } label: {
                    detailActionLabel(
                        vm.isInWatchlist ? String(localized: "detail_watchlist_remove") : String(localized: "detail_watchlist_add"),
                        icon: vm.isInWatchlist ? "checkmark" : "plus"
                    )
                }
                .buttonStyle(.plain)
                .disabled(vm.isLoading || vm.savingWatchlist)
                .frame(maxWidth: .infinity)

                Button {
                    guard auth.session != nil else { shellNavigation.presentLogin(); return }
                    showRatingSheet = true
                } label: {
                    detailActionLabel(
                        String(localized: "detail_rate"),
                        icon: vm.userRating != nil ? "star.fill" : "star"
                    )
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)

                ShareLink(item: Env.apiBaseURL.appendingPathComponent("films/\(film.id)", isDirectory: false)) {
                    detailActionLabel(String(localized: "detail_share_film"), icon: "square.and.arrow.up")
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, Spacing.lg)
    }

    private func detailActionLabel(_ title: String, icon: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.filmilaIconDetail)
                .foregroundStyle(FilmilaColors.textPrimary)
            Text(title)
                .font(.filmilaCaption)
                .foregroundStyle(FilmilaColors.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
    }

    private var lockedAccessCard: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(auth.session == nil
                ? (AppLanguage.prefersArabic ? "سجّل الدخول لعرض مكتبتك" : "Sign in to view your library")
                : (AppLanguage.prefersArabic ? "هذا الفيلم غير موجود في مكتبتك" : "This film is not in your library"))
                .font(.filmilaBodyMedium)
                .foregroundStyle(FilmilaColors.textPrimary)

            if auth.session == nil {
                Text(AppLanguage.prefersArabic ? "سجّل الدخول للتحقق من الأفلام المتاحة لحسابك." : "Sign in to check which films are available on your account.")
                    .font(.filmilaBody)
                    .foregroundStyle(FilmilaColors.textSecondary)

                Button(String(localized: "auth_sign_in")) {
                    shellNavigation.presentLogin()
                }
                .buttonStyle(FilmilaSecondaryButtonStyle(height: 42))
            } else {
                Text(AppLanguage.prefersArabic ? "يمكنك مشاهدة أفلامك المقتناة عبر حسابك في فلميلا" : "You can watch your acquired films through your Filmila account")
                    .font(.filmilaBody)
                    .foregroundStyle(FilmilaColors.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.md)
        .background(FilmilaColors.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(FilmilaColors.cardBorder, lineWidth: 1)
        )
    }

    private var ratingSheet: some View {
        ScrollView { ratingControls }
            .background(FilmilaColors.background.ignoresSafeArea())
            .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(300), .large])
            .presentationDragIndicator(.visible)
    }

    private var ratingControls: some View {
        VStack(spacing: Spacing.lg) {
            Text(String(localized: "detail_rate"))
                .font(.filmilaTitleSm)
                .foregroundStyle(FilmilaColors.textPrimary)

            if let message = vm.ratingFeedbackMessage {
                Text(message)
                    .font(.filmilaBody)
                    .foregroundStyle(FilmilaColors.textSecondary)
                    .multilineTextAlignment(.center)
            } else {
                Text(String(localized: "detail_rating_yours"))
                    .font(.filmilaCaption)
                    .foregroundStyle(FilmilaColors.textSecondary)
            }

            StarRatingView(
                rating: Binding(
                    get: { userStarBinding },
                    set: { newValue in
                        userStarBinding = newValue
                        if newValue >= 1, newValue <= 5 {
                            Task {
                                await vm.submitRating(newValue)
                                userStarBinding = vm.userRating ?? 0
                            }
                        }
                    }
                ),
                isInteractive: true
            )
            .disabled(vm.isLoading || vm.savingRating)
            if vm.savingRating { ProgressView() }
            if let error = vm.errorMessage {
                Text(error).font(.filmilaCaption).foregroundStyle(FilmilaColors.destructive)
            }

            Button(String(localized: "common_done")) {
                showRatingSheet = false
            }
            .buttonStyle(.borderedProminent)
            .tint(FilmilaColors.accent)
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity)
        .background(FilmilaColors.background.ignoresSafeArea())
    }

    private func descriptionSection(film: Film) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            if let desc = film.displayDescription, !desc.isEmpty {
                Text(AppLanguage.prefersArabic ? "عن الفيلم" : "About the film")
                    .font(.filmilaTitleSm)
                    .foregroundStyle(FilmilaColors.textPrimary)
                Text(desc)
                    .font(.filmilaBody)
                    .foregroundStyle(FilmilaColors.textSecondary)
            }

            if let genre = film.genre?.trimmingCharacters(in: .whitespacesAndNewlines), !genre.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Spacing.sm) {
                        ForEach(genreTags(from: genre), id: \.self) { tag in
                            Text(Film.localizedGenreName(tag))
                                .font(.filmilaCaptionMd)
                                .foregroundStyle(FilmilaColors.textSecondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(FilmilaColors.surfaceElevated)
                                .clipShape(Capsule())
                        }
                    }
                }
            }
        }
        .padding(.horizontal, Spacing.lg)
    }

    private func genreTags(from genre: String) -> [String] {
        genre
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private var ratingReviewsSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(String(localized: "detail_rating_reviews_heading"))
                .font(.filmilaTitleSm)
                .foregroundStyle(FilmilaColors.textPrimary)
                .padding(.horizontal, Spacing.lg)

            HStack(alignment: .center, spacing: Spacing.lg) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(vm.ratingCount > 0 ? String(format: "%.1f / 5", vm.averageRating) : "—")
                        .font(.filmilaDisplayMd)
                        .foregroundStyle(FilmilaColors.textPrimary)

                    StarRatingView(
                        rating: .constant(Int(vm.averageRating.rounded())),
                        isInteractive: false
                    )

                    if vm.ratingCount > 0 {
                        Text(String(format: String(localized: "detail_rating_total_format"), vm.ratingCount))
                            .font(.filmilaCaption)
                            .foregroundStyle(FilmilaColors.textSecondary)
                    }
                }

                Spacer(minLength: 0)

                VStack(alignment: .trailing, spacing: Spacing.sm) {
                    Text(String(localized: "detail_rate_this_film"))
                        .font(.filmilaCaption)
                        .foregroundStyle(FilmilaColors.textSecondary)

                    Button {
                        guard auth.session != nil else { shellNavigation.presentLogin(); return }
                        showRatingSheet = true
                    } label: {
                        StarRatingView(
                            rating: Binding(
                                get: { userStarBinding },
                                set: { _ in showRatingSheet = true }
                            ),
                            isInteractive: false
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(Spacing.lg)
            .background(FilmilaColors.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(FilmilaColors.cardBorder, lineWidth: 1)
            )
            .padding(.horizontal, Spacing.lg)
        }
    }

    private var commentsSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(String(localized: "detail_comments_heading"))
                .font(.filmilaTitleSm)
                .foregroundStyle(FilmilaColors.textPrimary)
                .padding(.horizontal, Spacing.lg)

            ForEach(vm.comments) { comment in
                CommentCell(
                    comment: comment,
                    canDelete: auth.session?.user.id == comment.userId,
                    onDelete: { commentPendingDeletion = comment.id }
                )
                    .padding(.horizontal, Spacing.lg)
            }

            HStack(alignment: .bottom, spacing: Spacing.sm) {
                TextField(String(localized: "detail_comment_placeholder"), text: $commentDraft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .padding(Spacing.md)
                    .background(FilmilaColors.surfaceElevated)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .lineLimit(1 ... 4)

                Button {
                    guard auth.session != nil else { shellNavigation.presentLogin(); return }
                    let text = commentDraft
                    Task {
                        if await vm.submitComment(text), commentDraft == text { commentDraft = "" }
                    }
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.filmilaIconDetail)
                        .frame(width: 44, height: 44)
                        .foregroundStyle(FilmilaColors.accent)
                }
                .accessibilityLabel(Text(String(localized: "community_send_comment")))
                .disabled(vm.sendingComment || vm.isLoading || commentDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, Spacing.lg)
        }
    }

}

#if DEBUG
#Preview {
    NavigationStack {
        FilmDetailView(filmId: 1, container: PreviewContainer())
            .environmentObject(NetworkMonitor())
            .environmentObject(PreviewContainer().deepLinkHandler)
    }
    .preferredColorScheme(.dark)
}
#endif

