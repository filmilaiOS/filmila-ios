import SwiftUI
import AVKit
import AVFoundation
import UIKit
import Combine
import Supabase

struct FilmDetailView: View {
    private let filmId: Int
    @State private var trailer: PublicTrailer?
    @State private var showingTrailer = false
    @State private var retryingAccess = false
    @State private var hasRequestedFilm = false
    private let container: AppContainer

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var networkMonitor: NetworkMonitor
    @EnvironmentObject private var auth: AuthService
    @EnvironmentObject private var language: AppLanguageController
    @Environment(\.shellNavigation) private var shellNavigation
    @StateObject private var vm: FilmDetailViewModel
    @State private var commentDraft = ""
    @State private var commentSentRevision = 0
    @State private var lastScrolledCommentRevision = 0
    @FocusState private var commentFocused: Bool
    @State private var playbackFilm: Film?
    @State private var userStarBinding: Int = 0
    @State private var showRatingSheet = false
    @State private var commentPendingDeletion: UUID?

    init(filmId: Int, container: AppContainer) {
        self.filmId = filmId
        self.container = container
        _vm = StateObject(wrappedValue: FilmDetailViewModel(filmId: filmId, container: container))
    }

    var body: some View {
        Group {
            if let film = vm.film {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24) {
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
                                    .padding(.horizontal, 20)
                            }
                            filmInformationSection(film: film)
                            Group {
                                sectionDivider
                                ratingReviewsSection
                                if vm.ratingsFailed {
                                    Button(language.localized("home_retry")) { Task { await vm.refreshRatingSummary() } }
                                        .font(.filmilaCaptionMd)
                                        .foregroundStyle(FilmilaColors.cinemaCyan)
                                        .frame(minHeight: 44)
                                        .padding(.horizontal, 20)
                                }
                            }
                            sectionDivider
                            commentsSection
                                .id("film-comments")
                            if auth.session != nil { commentComposer }
                            Color.clear.frame(height: 1).id("film-comments-end")
                                .accessibilityHidden(true)
                        }
                        .padding(.bottom, 24)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .task(id: commentFocused) {
                        guard commentFocused else { return }
                        // Wait for the inline editor and keyboard-safe viewport to settle.
                        do { try await Task.sleep(nanoseconds: 250_000_000) }
                        catch { return }
                        guard commentFocused, !Task.isCancelled else { return }
                        proxy.scrollTo("film-comments-end", anchor: .bottom)
                    }
                    .task(id: commentSentRevision) {
                        guard commentSentRevision > lastScrolledCommentRevision else { return }
                        lastScrolledCommentRevision = commentSentRevision
                        // Allow keyboard dismissal and the refreshed list to settle.
                        do { try await Task.sleep(nanoseconds: 300_000_000) }
                        catch { return }
                        guard !commentFocused else { return }
                        if reduceMotion {
                            proxy.scrollTo("film-comments-end", anchor: .bottom)
                        } else {
                            withAnimation(.easeOut(duration: 0.2)) {
                                proxy.scrollTo("film-comments-end", anchor: .bottom)
                            }
                        }
                    }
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
                .alert(language.localized("community_delete_comment_confirm"), isPresented: Binding(
                    get: { commentPendingDeletion != nil },
                    set: { if !$0 { commentPendingDeletion = nil } }
                )) {
                    Button(language.localized("common_cancel"), role: .cancel) { commentPendingDeletion = nil }
                    Button(language.localized("detail_comment_delete"), role: .destructive) {
                        guard let id = commentPendingDeletion else { return }
                        commentPendingDeletion = nil
                        let viewer = auth.session?.user.id
                        Task { await vm.deleteComment(id: id, viewer: viewer) }
                    }
                } message: {
                    Text(language.localized("detail_comment_delete_warning"))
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
            } else if !hasRequestedFilm || vm.isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .tint(FilmilaColors.accent)
            } else {
                VStack(spacing: Spacing.md) {
                    Image(systemName: "film")
                        .font(.filmilaIconHero)
                        .foregroundStyle(FilmilaColors.textMuted)
                    Text(language.localized("detail_unavailable_title"))
                        .font(.filmilaTitleSm)
                        .foregroundStyle(FilmilaColors.textPrimary)
                    Button(language.localized("home_retry")) {
                        Task { await vm.load(viewer: auth.session?.user.id) }
                    }
                    Text(vm.errorMessage ?? language.localized("detail_unavailable_body"))
                        .font(.filmilaBody)
                        .foregroundStyle(FilmilaColors.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(FilmilaColors.background.ignoresSafeArea())
        .onReceive(NotificationCenter.default.publisher(for: FilmWatchlistChange.notification)) { notification in
            guard let change = notification.object as? FilmWatchlistChange,
                  change.viewerID == auth.session?.user.id else { return }
            vm.applyWatchlistChange(change)
        }
        .onAppear { shellNavigation.filmVisibility(filmId, true) }
        .onDisappear { shellNavigation.filmVisibility(filmId, false) }
        .task(id: filmId) {
            trailer = nil
            let result = await PublicTrailer.fetch(filmId: filmId)
            if !Task.isCancelled { trailer = result }
        }
        .fullScreenCover(isPresented: $showingTrailer) {
            if let trailer { TrailerPlayer(url: trailer.url) }
        }
        .navigationTitle(vm.film == nil ? language.localized("detail_title") : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(FilmilaColors.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .onChange(of: auth.session?.user.id) { _ in
            commentDraft = ""
            commentFocused = false
            commentPendingDeletion = nil
            showRatingSheet = false
        }
        .task(id: auth.session?.user.id) {
            hasRequestedFilm = true
            await vm.load(viewer: auth.session?.user.id)
        }
    }

    @ViewBuilder
    private func actionButtons(film: Film) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            let canWatch = vm.accessState == .free || (vm.accessState == .purchased && vm.viewerID == auth.session?.user.id)
            if canWatch {
                Button {
                    playbackFilm = film
                } label: {
                    Label(language.localized("home_watch_now"), systemImage: "play.fill")
                        .font(.filmilaBodyMedium)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(FilmilaColors.primaryActionForeground)
                        .background(FilmilaCinematic.actionGradient, in: Capsule())
                        .overlay(Capsule().strokeBorder(FilmilaCinematic.glassBorder))
                }
                .buttonStyle(.plain)
                .disabled(vm.accessState == .checking)
            } else if vm.accessState == .checking || vm.viewerID != auth.session?.user.id {
                HStack(spacing: 12) {
                    ProgressView().tint(FilmilaColors.cinemaCyan)
                    Text(language.localized("access_checking"))
                        .font(.filmilaBody)
                        .foregroundStyle(FilmilaColors.textSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                .padding(12)
                .background(FilmilaColors.surface, in: RoundedRectangle(cornerRadius: 14))
            } else if vm.accessState == .verificationFailed {
                VStack(alignment: .leading, spacing: 12) {
                    Label(language.localized("access_failed"), systemImage: "exclamationmark.shield")
                        .font(.filmilaBody)
                        .foregroundStyle(FilmilaColors.textSecondary)
                    accessRetryButton
                }
                .padding(14)
                .background(FilmilaColors.surface, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(FilmilaColors.cardBorder))
            } else if !film.isFree {
                lockedAccessCard
            }
            if trailer != nil {
                Button { showingTrailer = true } label: {
                    Label(language.localized("detail_watch_trailer"), systemImage: "play.rectangle")
                        .font(.filmilaBodyMedium)
                        .foregroundStyle(FilmilaColors.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(FilmilaCinematic.glassFill, in: Capsule())
                        .overlay(Capsule().strokeBorder(FilmilaColors.cardBorder))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8),
                                     count: typeSize.isAccessibilitySize ? 2 : 4), spacing: 8) {
                Button {
                    guard auth.session != nil else { shellNavigation.presentFilmLogin(filmId); return }
                    guard vm.viewerID == auth.session?.user.id else { return }
                    Task { await vm.toggleWatchlist() }
                } label: {
                    detailActionLabel(
                        vm.isInWatchlist ? language.localized("detail_watchlist_remove") : language.localized("detail_watchlist_short"),
                        icon: vm.isInWatchlist ? "checkmark" : "plus",
                        active: vm.isInWatchlist,
                        busy: vm.savingWatchlist
                    )
                }
                .buttonStyle(.plain)
                .disabled(vm.isLoading || vm.savingWatchlist)
                .accessibilityAddTraits(vm.isInWatchlist ? .isSelected : [])
                .frame(maxWidth: .infinity)

                Button {
                    guard auth.session != nil else { shellNavigation.presentFilmLogin(filmId); return }
                    guard vm.viewerID == auth.session?.user.id else { return }
                    Task { await vm.toggleFavorite() }
                } label: {
                    detailActionLabel(
                        language.localized(vm.isInFavorites ? "detail_favorite_remove" : "detail_favorite_add"),
                        icon: vm.isInFavorites ? "heart.fill" : "heart",
                        active: vm.isInFavorites,
                        busy: vm.savingFavorite
                    )
                }
                .buttonStyle(.plain)
                .disabled(vm.isLoading || vm.savingFavorite)
                .accessibilityAddTraits(vm.isInFavorites ? .isSelected : [])
                .frame(maxWidth: .infinity)

                Button {
                    guard auth.session != nil else { shellNavigation.presentFilmLogin(filmId); return }
                    showRatingSheet = true
                } label: {
                    detailActionLabel(
                        language.localized("detail_rate"),
                        icon: vm.userRating != nil ? "star.fill" : "star",
                        active: vm.userRating != nil
                    )
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)

                ShareLink(item: Env.apiBaseURL.appendingPathComponent("films/\(film.id)", isDirectory: false)) {
                    detailActionLabel(language.localized("detail_share_short"), icon: "square.and.arrow.up")
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 20)
    }

    private func detailActionLabel(_ title: String, icon: String, active: Bool = false,
                                   busy: Bool = false) -> some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(active ? FilmilaColors.accentSubtle : FilmilaCinematic.glassFill)
                if busy {
                    ProgressView().tint(FilmilaColors.cinemaCyan)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(active ? FilmilaColors.cinemaCyan : FilmilaColors.textPrimary)
                }
            }
            .frame(width: 46, height: 46)
            .overlay(Circle().strokeBorder(active ? FilmilaColors.cinemaCyan.opacity(0.45) : FilmilaColors.cardBorder))
            .accessibilityHidden(true)

            Text(title)
                .font(.filmilaCaption)
                .foregroundStyle(active ? FilmilaColors.cinemaCyan : FilmilaColors.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .top)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var accessRetryButton: some View {
        Button(language.localized("detail_retry_access")) {
            guard !retryingAccess, vm.accessState != .checking else { return }
            retryingAccess = true
            Task {
                defer { retryingAccess = false }
                await vm.checkAccess()
            }
        }
        .font(.filmilaBodyMedium)
        .buttonStyle(FilmilaPrimaryButtonStyle())
        .disabled(retryingAccess)
        .opacity(retryingAccess ? 0.6 : 1)
    }

    private var lockedAccessCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: auth.session == nil ? "person.crop.circle" : "lock.shield")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(FilmilaColors.cinemaCyan)
                    .frame(width: 38, height: 38)
                    .background(FilmilaColors.cinemaCyan.opacity(0.10), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(language.localized(auth.session == nil ? "detail_locked_guest_title" : "detail_locked_title"))
                        .font(.filmilaBodyMedium)
                        .foregroundStyle(FilmilaColors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(language.localized(auth.session == nil ? "detail_locked_guest_body" : "detail_locked_signed_in_body"))
                        .font(.filmilaCaptionMd)
                        .foregroundStyle(FilmilaColors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if auth.session == nil {
                Button(language.localized("auth_sign_in")) {
                    shellNavigation.presentFilmLogin(filmId)
                }
                .font(.filmilaBodyMedium)
                .buttonStyle(FilmilaPrimaryButtonStyle())
            } else {
                accessRetryButton
                Button {
                    shellNavigation.navigateBrowse(.myList)
                } label: {
                    Label(language.localized("detail_open_library"), systemImage: "film")
                        .font(.filmilaCaptionMd)
                        .foregroundStyle(FilmilaColors.cinemaCyan)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(FilmilaColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(FilmilaColors.cardBorder))
    }

    private var ratingSheet: some View {
        ScrollView { ratingControls }
            .background(FilmilaColors.background.ignoresSafeArea())
            .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(360), .large])
            .presentationDragIndicator(.visible)
    }

    private var ratingControls: some View {
        VStack(spacing: Spacing.lg) {
            VStack(spacing: 6) {
                Text(language.localized("detail_rate"))
                    .font(.filmilaTitle)
                    .foregroundStyle(FilmilaColors.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                if let title = vm.film?.displayTitle {
                    Text(title)
                        .font(.filmilaBody)
                        .foregroundStyle(FilmilaColors.textSecondary)
                        .multilineTextAlignment(.center)
                }
            }

            if let message = vm.ratingFeedbackMessage {
                Text(message)
                    .font(.filmilaBody)
                    .foregroundStyle(FilmilaColors.textSecondary)
                    .multilineTextAlignment(.center)
            } else {
                Text(language.localized("detail_rating_yours"))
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

            Button(language.localized("common_done")) {
                showRatingSheet = false
            }
            .font(.filmilaBodyMedium)
            .buttonStyle(FilmilaPrimaryButtonStyle())
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity)
        .background(FilmilaColors.background.ignoresSafeArea())
    }

    @ViewBuilder
    private func filmInformationSection(film: Film) -> some View {
        if film.displayDescription?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ||
            vm.filmmakerProfile != nil || film.publicFilmmakerDisplayName != nil {
            sectionDivider
        }
        descriptionSection(film: film)
        if let filmmaker = vm.filmmakerProfile {
            FilmHeroView(film: film, container: container).directorSection(filmmaker)
        } else if let name = film.publicFilmmakerDisplayName {
            VStack(alignment: .leading, spacing: 10) {
                sectionHeading("detail_director", icon: "person.crop.circle")
                Text(name)
                    .font(.filmilaBodyMedium)
                    .foregroundStyle(FilmilaColors.textPrimary)
            }
            .padding(.horizontal, 20)
        }
    }

    private var sectionDivider: some View {
        Rectangle()
            .fill(FilmilaColors.cardBorder)
            .frame(height: 1)
            .padding(.horizontal, 20)
            .accessibilityHidden(true)
    }

    private func sectionHeading(_ key: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(FilmilaColors.accent)
                .accessibilityHidden(true)
            Text(language.localized(key))
                .font(.filmilaTitle)
                .foregroundStyle(FilmilaColors.textPrimary)
                .accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder
    private func descriptionSection(film: Film) -> some View {
        if let desc = film.displayDescription?.trimmingCharacters(in: .whitespacesAndNewlines), !desc.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                sectionHeading("detail_about_heading", icon: "film")
                Text(desc)
                    .font(.filmilaBody)
                    .foregroundStyle(FilmilaColors.textSecondary)
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20)
        }
    }

    private var hasPublishedAverage: Bool {
        Film.hasDisplayableAverageRating(vm.averageRating)
    }

    private var ratingReviewsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading("detail_rating_heading", icon: "star")

            VStack(alignment: .leading, spacing: 14) {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 12) {
                        averageRatingSummary
                        personalRatingSummary
                    }
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .center, spacing: 12) {
                            averageRatingSummary
                            Spacer(minLength: 8)
                            personalRatingSummary
                        }
                        VStack(alignment: .leading, spacing: 12) {
                            averageRatingSummary
                            personalRatingSummary
                        }
                    }
                }
                Button {
                    guard auth.session != nil else { shellNavigation.presentFilmLogin(filmId); return }
                    showRatingSheet = true
                } label: {
                    Label(language.localized(vm.userRating == nil ? "detail_rate" : "detail_edit_rating"), systemImage: "star")
                        .font(.filmilaBodyMedium)
                        .foregroundStyle(FilmilaColors.cinemaCyan)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(FilmilaColors.cinemaCyan.opacity(0.08), in: Capsule())
                        .overlay(Capsule().strokeBorder(FilmilaColors.cinemaCyan.opacity(0.25)))
                }
                .buttonStyle(.plain)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(FilmilaColors.surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(FilmilaColors.cardBorder))
        }
        .padding(.horizontal, 20)
    }

    private var averageRatingSummary: some View {
        VStack(alignment: .leading, spacing: 4) {
            if hasPublishedAverage {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "star.fill")
                        .font(.filmilaIconRating)
                        .foregroundStyle(FilmilaColors.cinemaCyan)
                        .accessibilityHidden(true)
                    Text(String(format: language.localized("detail_average_out_of_five"),
                                Film.formattedAverageRating(vm.averageRating)))
                        .font(.filmilaDisplayMd.monospacedDigit())
                        .foregroundStyle(FilmilaColors.textPrimary)
                }
                .accessibilityElement(children: .combine)
                if vm.ratingCount > 0 {
                    Text(String(format: language.localized("detail_rating_total_format"), vm.ratingCount))
                        .font(.filmilaCaption)
                        .foregroundStyle(FilmilaColors.textSecondary)
                }
            } else if vm.isLoading {
                ProgressView().tint(FilmilaColors.cinemaCyan)
                    .frame(minHeight: 32)
            } else {
                Text(language.localized((vm.ratingsFailed || vm.ratingCount > 0) ? "detail_ratings_unavailable" : "detail_no_ratings"))
                    .font(.filmilaBodyMedium)
                    .foregroundStyle(FilmilaColors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var personalRatingSummary: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(language.localized("detail_rating_yours"))
                .font(.filmilaCaption)
                .foregroundStyle(FilmilaColors.textSecondary)
            if auth.session == nil {
                Text(language.localized("detail_rating_sign_in"))
                    .font(.filmilaCaptionMd)
                    .foregroundStyle(FilmilaColors.textMuted)
            } else if let rating = vm.userRating, (1...5).contains(rating) {
                Text(String(format: language.localized("rating_value"), rating, 5))
                    .font(.filmilaBodyMedium)
                    .foregroundStyle(FilmilaColors.cinemaCyan)
            } else if vm.isLoading {
                ProgressView().tint(FilmilaColors.cinemaCyan)
            } else {
                Text(language.localized("detail_not_rated"))
                    .font(.filmilaBodyMedium)
                    .foregroundStyle(FilmilaColors.textMuted)
            }
        }
    }

    private var commentsSection: some View {
        LazyVStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: 8) {
                sectionHeading("detail_comments_heading", icon: "bubble.left")
                Spacer(minLength: 8)
                if !vm.comments.isEmpty, !vm.commentsFailed {
                    Text("\(vm.comments.count)")
                        .font(.filmilaCaptionMd.monospacedDigit())
                        .foregroundStyle(FilmilaColors.textMuted)
                }
            }
            .padding(.horizontal, 20)

            if vm.commentsLoading && vm.comments.isEmpty {
                ProgressView().tint(FilmilaColors.accent)
                    .frame(maxWidth: .infinity, minHeight: 44)
            } else if vm.commentsFailed {
                VStack(alignment: .leading, spacing: 4) {
                    Text(language.localized("film_comments_load_failed"))
                        .font(.filmilaCaption)
                        .foregroundStyle(FilmilaColors.textSecondary)
                    Button(language.localized("home_retry")) { Task { await vm.refreshComments() } }
                        .frame(minHeight: 44)
                }
                .padding(.horizontal, 20)
            }
            ForEach(vm.comments) { comment in
                CommentCell(
                    comment: comment,
                    currentProfile: auth.profile,
                    canDelete: auth.session?.user.id == comment.userId,
                    onDelete: { commentPendingDeletion = comment.id }
                )
                    .padding(.horizontal, 20)
            }

            if vm.comments.isEmpty && !vm.commentsLoading && !vm.commentsFailed {
                Text(language.localized("community_comments_empty"))
                    .font(.filmilaBody)
                    .foregroundStyle(FilmilaColors.textSecondary)
                    .padding(.horizontal, 20)
            }
            if auth.session == nil {
                Button { shellNavigation.presentFilmLogin(filmId) } label: {
                    Label(language.localized("detail_sign_in_to_comment"), systemImage: "bubble.left")
                        .font(.filmilaBodyMedium)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(FilmilaColors.accent)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 20)
            }
        }
    }

    private var commentComposer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let message = vm.commentFeedbackMessage {
                Text(message)
                    .font(.filmilaCaption)
                    .foregroundStyle(FilmilaColors.textSecondary)
                    .accessibilityLabel(Text(message))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }

            if let viewer = auth.session?.user.id {
                FilmilaReplyDock(text: $commentDraft, focus: $commentFocused,
                    placeholder: language.localized("detail_comment_placeholder"),
                    sendTitle: language.prefersArabic ? "تعليق" : "Comment",
                    avatarURL: auth.displayAvatarURL, canSend: canSendComment,
                    sending: vm.sendingComment, count: commentCharacterCount, limit: 1000, resetRevision: commentSentRevision) {
                    let text = commentDraft
                    Task {
                        if await vm.submitComment(text, viewer: viewer), viewer == auth.session?.user.id, commentDraft == text {
                            commentDraft = ""
                            commentSentRevision += 1
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    private var commentCharacterCount: Int {
        commentDraft.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count
    }

    private var canSendComment: Bool {
        auth.session != nil && vm.viewerID == auth.session?.user.id && !vm.sendingComment &&
            commentCharacterCount > 0 && commentCharacterCount <= 1000
    }

}

#if DEBUG
#Preview {
    NavigationStack {
        FilmDetailView(filmId: 1, container: PreviewContainer())
            .environmentObject(NetworkMonitor())
            .environmentObject(AppLanguageController.shared)
            .environmentObject(PreviewContainer().deepLinkHandler)
    }
    .preferredColorScheme(.dark)
}
#endif

// Only the website's public trailer bucket is eligible for preview playback.
struct PublicTrailer {
    let url: URL

    init?(filmId: Int, path: String) {
        guard filmId > 0, ["mp4", "webm"].contains(where: { path == "\(filmId)/trailer.\($0)" }) else { return nil }
        url = Env.supabaseURL.appendingPathComponent("storage/v1/object/public/film-trailers/\(path)")
    }

    static func fetch(filmId: Int) async -> PublicTrailer? {
        struct Row: Decodable { let trailer_path: String? }
        do {
            let row: Row = try await SupabaseManager.shared.client.from("films")
                .select("trailer_path").eq("id", value: filmId).eq("status", value: "approved")
                .single().execute().value
            guard let path = row.trailer_path else { return nil }
            return PublicTrailer(filmId: filmId, path: path)
        } catch { return nil }
    }
}

private struct TrailerPlayer: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var language: AppLanguageController
    @State private var player = AVPlayer()
    @State private var failed = false
    @State private var rotation = 0
    @State private var ownsAudioSession = false

    var body: some View {
        GeometryReader { proxy in
            let wide = rotation != 0
            ZStack {
                VideoPlayer(player: player)
                if failed {
                    VStack {
                        Text(language.localized("player_error_unavailable"))
                        Button(language.localized("player_retry")) { start() }
                    }
                    .padding().background(.regularMaterial)
                }
            }
            .overlay(alignment: .top) {
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(Text(language.localized("common_done")))
                    Spacer()
                    Button {
                        rotation = wide ? 0 : (UIDevice.current.orientation == .landscapeRight ? -90 : 90)
                    } label: {
                        Label(language.localized(wide ? "trailer_portrait" : "trailer_rotate"),
                              systemImage: "rotate.right")
                            .padding(.horizontal, 12).frame(minHeight: 44)
                    }
                }
                .foregroundStyle(.white)
                .background(.black.opacity(0.55))
            }
            // Rotate the controls and picture together without changing the app's orientation policy.
            .frame(width: wide ? proxy.size.height : proxy.size.width,
                   height: wide ? proxy.size.width : proxy.size.height)
            .rotationEffect(.degrees(Double(rotation)))
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .background(Color.black.ignoresSafeArea())
        .statusBarHidden()
        .onAppear {
            UIDevice.current.beginGeneratingDeviceOrientationNotifications()
            followDevice()
            start()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            followDevice()
        }
        .onDisappear {
            UIDevice.current.endGeneratingDeviceOrientationNotifications()
            player.pause()
            player.replaceCurrentItem(with: nil)
            if ownsAudioSession {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                ownsAudioSession = false
            }
        }
        .onReceive(player.publisher(for: \.currentItem).compactMap { $0 }
            .map { $0.publisher(for: \.status) }.switchToLatest().receive(on: DispatchQueue.main)) {
            failed = $0 == .failed
        }
    }

    private func followDevice() {
        switch UIDevice.current.orientation {
        case .landscapeLeft: rotation = 90
        case .landscapeRight: rotation = -90
        case .portrait: rotation = 0
        default: break
        }
    }

    private func start() {
        failed = false
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
            ownsAudioSession = true
        } catch {
            PlaybackLogger.logError("Trailer audio configuration failed", error: error)
            failed = true
            return
        }
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        player.play()
    }
}
