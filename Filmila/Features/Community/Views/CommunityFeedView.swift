import SwiftUI
import AVKit
import Supabase
import PhotosUI
import UIKit
import ImageIO

/// Pure grouping logic: never publish a truncated batch as an authoritative count.
struct SocialEngagementBatch {
    struct Row: Decodable, Equatable, Sendable {
        let post_id: UUID
        let user_id: UUID
    }

    struct Snapshot: Equatable, Sendable {
        let likeUsers: [UUID]
        let replyUsers: [UUID]
    }

    static func assemble(ids: [UUID], likes: [Row], replies: [Row],
                         expectedLikes: Int?, expectedReplies: Int?) -> [UUID: Snapshot]? {
        guard expectedLikes == likes.count, expectedReplies == replies.count else { return nil }
        let requested = Set(ids)
        guard likes.allSatisfy({ requested.contains($0.post_id) }),
              replies.allSatisfy({ requested.contains($0.post_id) }) else { return nil }
        let likesByPost = Dictionary(grouping: likes, by: \.post_id)
        let repliesByPost = Dictionary(grouping: replies, by: \.post_id)
        return Dictionary(uniqueKeysWithValues: requested.map { id in
            // Match the existing card's first 100 replies, in server order, before block filtering.
            (id, Snapshot(likeUsers: (likesByPost[id] ?? []).map(\.user_id),
                          replyUsers: (repliesByPost[id] ?? []).prefix(100).map(\.user_id)))
        })
    }
}

// The social row remains a compatibility record (handle, relationships and content).
// Adopting the primary name requires a deliberate action with a fresh account check.
private enum PrimarySocialIdentity {
    struct PrimaryRow: Decodable { let id: UUID; let display_name: String? }
    struct SocialRow: Decodable { let user_id: UUID; let display_name: String }
    struct NameChange: Encodable { let display_name: String }
    struct Changed: Error {}

    static func read(_ viewer: UUID, client: SupabaseClient) async throws -> String? {
        try CommentWriteIdentity.require(expected: viewer, actual: try await client.auth.session.user.id)
        let rows: [PrimaryRow] = try await client.from("profiles")
            .select("id,display_name").eq("id", value: viewer.uuidString).limit(1).execute().value
        try CommentWriteIdentity.require(expected: viewer, actual: try await client.auth.session.user.id)
        guard let row = rows.first, row.id == viewer else { throw Changed() }
        return Profile.publicSocialName(row.display_name)
    }

    static func adopt(viewer: UUID, old: String, proposed: String, client: SupabaseClient) async throws {
        guard try await read(viewer, client: client) == proposed,
              Profile.publicSocialName(proposed) == proposed else { throw Changed() }
        try Task.checkCancellation()
        try CommentWriteIdentity.require(expected: viewer, actual: try await client.auth.session.user.id)
        // Compare-and-set: never overwrite a change made since the confirmation was shown.
        let rows: [SocialRow] = try await client.from("social_profiles")
            .update(NameChange(display_name: proposed))
            .eq("user_id", value: viewer.uuidString).eq("display_name", value: old)
            .select("user_id,display_name").execute().value
        try CommentWriteIdentity.require(expected: viewer, actual: try await client.auth.session.user.id)
        guard rows.count == 1, rows.first?.user_id == viewer,
              rows.first?.display_name == proposed else { throw Changed() }
    }
}

private enum FeedEngagementState: Equatable {
    case pending
    case ready(SocialEngagementBatch.Snapshot)
    case fallback
}

private struct FeedEngagementRequest: Equatable {
    let ids: [UUID]
    let viewer: UUID?
    let revision: Int
}

struct CommunityFeedView: View {
    @StateObject private var vm: CommunityFeedViewModel
    @Environment(\.container) private var container
    @Environment(\.shellNavigation) private var shellNavigation
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var section: Section?
    @State private var categoryID: Int?
    private enum Section { case social, explore, cinema, films, discussions }
    private let lavender = FilmilaColors.accentBright
    @State private var newestFirst = true
    private enum ExploreFilter: CaseIterable { case all, posts, accounts, movies }
    @State private var exploreFilter: ExploreFilter = .all
    @State private var exploreQuery = ""
    @FocusState private var exploreFocused: Bool
    @State private var visibleLimit = 15
    @State private var followingOnly = false
    @State private var followingIDs: Set<UUID> = []
    @State private var followedMembers: [SocialMember] = []
    @State private var followingLoading = false
    @State private var selectedSocialProfile: SocialProfileRoute?
    private struct SocialProfileRoute: Identifiable { let id: UUID }
    @State private var followError = false
    @EnvironmentObject private var auth: AuthService
    @State private var socialPosts: [SocialPost] = []
    @State private var linkedMovies: [SocialCuratedMovie] = []
    @State private var linkedFilms: [SocialAvailableFilm] = []
    @State private var featuredMovies: [SocialCuratedMovie] = []
    @State private var socialMembers: [SocialMember] = []
    @State private var socialBlocked: Set<UUID> = []
    @State private var socialActionError: String?
    @State private var deletingPost: SocialPost?
    @State private var editingPost: SocialPost?
    @State private var editDraft = ""
    @State private var editError: String?
    @State private var postMutationBusy = false
    @State private var socialError: String?
    @State private var socialLoading = false
    @State private var socialGeneration = 0
    @State private var engagementRevision = 0
    @State private var feedSnapshots: [UUID: SocialEngagementBatch.Snapshot] = [:]
    @State private var feedFallbackIDs: Set<UUID> = []
    @State private var showingProfile = false
    @State private var composing = false
    @State private var draft = ""
    @State private var handle = ""
    @State private var primaryName: String?
    @State private var existingSocialName: String?
    @State private var identitySaving = false
    @State private var publishing = false
    @State private var publishError: String?
    @State private var needsProfile = false
    @State private var profileCheckLoading = false
    @State private var profileChecked = false
    @State private var composerViewer: UUID?
    @State private var uploadedPhotoKey: String?
    @State private var postNotice: String?
    @State private var photo: PhotosPickerItem?
    @State private var photoData: Data?
    @State private var photoPreview: UIImage?
    @State private var photoLoading = false
    @State private var preparedPhotoItem: PhotosPickerItem?
    private var client: SupabaseClient { SupabaseManager.shared.client }
    private var ar: Bool { locale.language.languageCode?.identifier == "ar" }
    private func tr(_ arabic: String, _ english: String) -> String { ar ? arabic : english }

    private let embeddedInTab: Bool

    init(container: AppContainer, embeddedInTab: Bool = false) {
        self.embeddedInTab = embeddedInTab
        _vm = StateObject(wrappedValue: CommunityFeedViewModel(container: container))
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if let section {
                    Button {
                        self.section = nil
                        categoryID = nil
                    } label: {
                        Label(tr("المجتمع", "Community"), systemImage: "chevron.backward")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(FilmilaColors.accent)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    switch section {
                    case .social:
                        socialSpace
                    case .explore:
                        exploreSpace
                    case .cinema:
                        SocialCinemaLibraryView(container: container)
                    case .films, .discussions:
                        Text(section == .films ? tr("نادي الأفلام", "Film Club") : tr("النقاشات والمقالات", "Discussions & articles"))
                            .font(.filmilaDisplayMd)
                            .accessibilityAddTraits(.isHeader)
                        if section == .discussions {
                            filters
                                .padding(.bottom, 10)
                        } else {
                            Text(tr("اختر فيلمًا واقرأ آراء المشاهدين وشارك برأيك.", "Choose a film to read and join the conversation."))
                                .font(.subheadline)
                                .foregroundStyle(FilmilaColors.textSecondary)
                                .padding(.bottom, 8)
                        }
                        content(section)

                    }
                } else {
                    socialLanding
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 12)
            .frame(maxWidth: 650)
            .frame(maxWidth: .infinity)
        }
        .background(FilmilaColors.background.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .navigationDestination(isPresented: Binding(get: { selectedPostID != nil }, set: { if !$0 { selectedPostID = nil; detailFilm = nil } })) {
            Group {
                if let id = selectedPostID, let post = socialPosts.first(where: { $0.id == id }) {
                    NativeSocialEngagement(postID: post.id, blocked: socialBlocked, showReplies: true,
                        detailHeader: AnyView(socialPostCard(post, detail: true)),
                        shareText: post.content,
                        replyName: { uid in socialMembers.first(where: { $0.user_id == uid })?.display_name },
                        replyAvatar: { uid in
                            guard let key = socialMembers.first(where: { $0.user_id == uid })?.avatar_url else { return nil }
                            return imageURL(key)
                        },
                        onReplyProfile: { uid in selectedSocialProfile = SocialProfileRoute(id: uid) },
                        onSnapshot: { snapshot, viewer in
                            storeEngagement(snapshot, for: post.id, viewer: viewer)
                        })
                        .task(id: post.film_id) {
                            detailFilm = nil
                            guard let filmID = post.film_id else { return }
                            if let cached = linkedFilms.first(where: { $0.id == filmID }) {
                                detailFilm = cached
                                return
                            }
                            let rows: [SocialAvailableFilm]? = try? await client.from("film_catalog")
                                .select("id,title,thumbnail_url,filmmaker,genre")
                                .eq("status", value: "approved").eq("id", value: filmID).execute().value
                            guard !Task.isCancelled, selectedPostID == id else { return }
                            detailFilm = rows?.first
                        }
                } else {
                    Text(tr("المنشور غير متاح", "Post unavailable")).padding()
                }
            }
            .background(FilmilaColors.background.ignoresSafeArea())
            .navigationTitle(tr("المنشور", "Post"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .tint(lavender)
        .task(id: auth.session?.user.id) {
            await refreshHub()
        }
        .refreshable {
            await refreshHub()
            if followingOnly { await loadFollowing() }
        }
        .task(id: engagementRequest) {
            await loadFeedEngagement(engagementRequest)
        }
        .sheet(isPresented: $composing) { composer }
        .sheet(item: $editingPost) { post in
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        TextEditor(text: $editDraft)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 120, maxHeight: 220)
                            .padding(8)
                            .background(FilmilaColors.surface, in: RoundedRectangle(cornerRadius: 12))
                        Text("\(editDraft.count)/2000").font(.caption).foregroundStyle(editDraft.count > 2000 ? FilmilaColors.destructive : FilmilaColors.textSecondary)
                        if let editError { Text(editError).font(.caption).foregroundStyle(FilmilaColors.destructive) }
                    }
                    .padding(20)
                }
                .scrollDismissesKeyboard(.interactively)
                .background(FilmilaColors.background)
                .navigationTitle(tr("تعديل المنشور", "Edit post"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(tr("إلغاء", "Cancel")) { editingPost = nil }.disabled(postMutationBusy)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(tr("حفظ", "Save")) { Task { await updateSocialPost(post) } }
                            .disabled(postMutationBusy || editDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || editDraft.count > 2000)
                    }
                }
                .interactiveDismissDisabled(postMutationBusy)
            }.tint(lavender)
        }
        .alert(tr("حذف المنشور؟", "Delete post?"), isPresented: Binding(
            get: { deletingPost != nil },
            set: { if !$0 { deletingPost = nil } }
        ), presenting: deletingPost) { post in
            Button(tr("حذف", "Delete"), role: .destructive) {
                deletingPost = nil
                Task { await deleteSocialPost(post) }
            }
            Button(tr("إلغاء", "Cancel"), role: .cancel) { deletingPost = nil }
        } message: { _ in
            Text(tr("سيُحذف المنشور نهائيًا ولا يمكن التراجع.", "This post will be permanently deleted."))
        }
        .sheet(item: $selectedSocialProfile, onDismiss: {
            Task {
                await loadSocial()
                if followingOnly { await loadFollowing() }
            }
        }) { route in
            NavigationStack {
                NativePublicCinemaProfile(userID: route.id)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(tr("رجوع", "Back")) { selectedSocialProfile = nil }
                        }
                    }
            }
            .environment(\.layoutDirection, ar ? .rightToLeft : .leftToRight)
        }
        .sheet(isPresented: $showingProfile, onDismiss: { Task { await loadSocial() } }) {
            NavigationStack { NativeCinemaProfile(presentedAsSheet: true) }
                .environment(\.layoutDirection, ar ? .rightToLeft : .leftToRight)
        }
        .task(id: photo) {
            await preparePhoto(photo)
        }
    }

    // Show the latest posts directly, with shortcuts to the other community areas.
    private var socialLanding: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("المجتمع", "Community")).font(.filmilaDisplayMd).accessibilityAddTraits(.isHeader)
                    Text(tr("مساحة لعشاق الأفلام القصيرة وصنّاعها", "A space for short film lovers and creators"))
                        .font(.subheadline).foregroundStyle(FilmilaColors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if auth.session != nil {
                    Button { showingProfile = true } label: {
                        Image(systemName: "person.crop.circle").font(.system(size: 19, weight: .medium)).foregroundStyle(FilmilaColors.cinemaCyan).frame(width: 44, height: 44)
                            .background(FilmilaColors.surfaceElevated, in: Circle())
                            .overlay(Circle().strokeBorder(FilmilaColors.cardBorder))
                    }.accessibilityLabel(tr("نشاطي السينمائي", "My cinema activity"))
                }
                Button { section = .explore } label: {
                    Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .medium)).foregroundStyle(FilmilaColors.textPrimary).frame(width: 44, height: 44)
                        .background(FilmilaColors.surfaceElevated, in: Circle())
                        .overlay(Circle().strokeBorder(FilmilaColors.cardBorder))
                }.accessibilityLabel(tr("استكشف المجتمع", "Explore community"))
            }
            .padding(.vertical, 8)
            if let postNotice {
                HStack {
                    Text(postNotice).font(.caption).foregroundStyle(FilmilaColors.cinemaCyan)
                    Spacer(minLength: 0)
                    Button { self.postNotice = nil } label: {
                        Image(systemName: "xmark").frame(width: 44, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel(tr("إغلاق التنبيه", "Dismiss confirmation"))
                }
            }
            editorialPreview
            cinemaCalendarPreview
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    communityPill(tr("الكل", "All"), selected: true) { section = nil; categoryID = nil; followingOnly = false }
                    communityPill(tr("نادي السينما", "Film club"), highlighted: true) { section = .films }
                    communityPill(tr("السينما والنقاش", "Cinema & discussion")) { categoryID = nil; section = .discussions }
                    communityPill(tr("الأفلام", "Films")) { section = .cinema }
                    communityPill(tr("استكشف", "Explore"), icon: "magnifyingglass") { section = .explore }
                }
            }
            if let post = vm.posts.filter({ $0.isFilmClub }).max(by: { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) }) {
                VStack(alignment: .leading, spacing: 10) {
                    Button { section = .films } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    Image(systemName: "film").foregroundStyle(FilmilaColors.accent)
                                    Text(tr("نادي السينما", "Film Club")).foregroundStyle(FilmilaColors.textPrimary)
                                }.font(.filmilaTitle)
                                Text(tr("نقاشات وتحليلات وآراء سينمائية", "Discussions, analysis and film opinions"))
                                    .font(.caption).foregroundStyle(FilmilaColors.textSecondary)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.forward")
                                .font(.caption.bold()).foregroundStyle(FilmilaColors.accent).frame(width: 44, height: 44)
                                .background(FilmilaColors.surfaceBright, in: Circle())
                        }.padding(4)
                    }.buttonStyle(.plain)
                    NavigationLink {
                        PostDetailView(postId: post.id, container: container)
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            CachedAsyncImage(url: post.imageUrl, contentMode: .fill)
                                .frame(width: 80, height: 120)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                            VStack(alignment: .leading, spacing: 5) {
                                Text(tr("نقاش مميز", "Featured discussion"))
                                    .font(.caption2.bold()).foregroundStyle(Color.white)
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(FilmilaColors.accent, in: Capsule())
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                                featuredFilmTitle(post.title)
                                if let content = post.content {
                                    Text(content).font(.caption).lineLimit(2).foregroundStyle(FilmilaColors.textSecondary)
                                }
                                Label(tr("انضم للنقاش", "Join the discussion"), systemImage: "arrow.forward")
                                    .font(.caption.weight(.semibold)).foregroundStyle(FilmilaColors.accent)
                                    .padding(.top, 4)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(10)
                        .background(FilmilaColors.surface, in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(FilmilaColors.cardBorder))
                    }.buttonStyle(.plain)
                }
                .padding(12)
                .background {
                    RoundedRectangle(cornerRadius: 18)
                        .fill(FilmilaColors.surfaceElevated)
                }
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(FilmilaColors.cardBorder))
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(tr("حوارات السينما", "Cinema conversations"))
                        .font(.filmilaTitle)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Button { categoryID = nil; section = .discussions } label: {
                        Text(tr("جميع النقاشات", "All discussions"))
                            .font(.filmilaCaptionMd)
                            .foregroundStyle(FilmilaColors.accent)
                            .frame(minHeight: 44)
                    }.buttonStyle(.plain)
                }
                Button { openComposer() } label: {
                    Label(tr("شارك أفكارك", "Share your thoughts"), systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(FilmilaColors.primaryActionForeground)
                        .padding(.horizontal, 18)
                        .frame(minHeight: 44)
                        .background(FilmilaColors.primaryActionFill, in: Capsule())
                }.buttonStyle(.plain)
                socialSpace
            }
        }
    }

    private var editorialPreview: some View {
        CommunityEditorialVideo()
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(
                LinearGradient(colors: [FilmilaColors.accent.opacity(0.55), FilmilaColors.cinemaCyan.opacity(0.45), FilmilaColors.cinemaBlue.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
            .shadow(color: FilmilaColors.accent.opacity(0.16), radius: 10, x: -2, y: 2)
            .shadow(color: FilmilaColors.cinemaCyan.opacity(0.12), radius: 10, x: 2, y: -2)
    }

    private var cinemaCalendarPreview: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("تقويم السينما", "Cinema calendar"))
                .font(.filmilaTitle)
            HStack(alignment: .top, spacing: 10) {
                calendarPreviewCard(tr("عروض الأفلام", "Film screenings"), icon: "film")
                calendarPreviewCard(tr("المهرجانات", "Festivals"), icon: "calendar")
            }
        }
    }

    private func calendarPreviewCard(_ title: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(icon == "calendar" ? FilmilaColors.cinemaCyan : FilmilaColors.accent)
            Text(title).font(.subheadline.weight(.semibold))
            Text(tr("لا توجد مواعيد معلنة", "No dates listed"))
                .font(.caption2)
                .foregroundStyle(FilmilaColors.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(FilmilaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(FilmilaColors.cardBorder))
    }

    // Local vector artwork: no network requests or external assets.
    private func cinemaArtwork(projector: Bool) -> some View {
        Canvas { context, size in
            let scale = min(size.width / 128, size.height / 76)
            var ctx = context
            ctx.scaleBy(x: scale, y: scale)
            func reel(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
                let rect = CGRect(x: x-r, y: y-r, width: r*2, height: r*2)
                ctx.fill(Path(ellipseIn: rect), with: .linearGradient(Gradient(colors: [lavender.opacity(0.85), Color.black]), startPoint: CGPoint(x: x-r,y: y-r), endPoint: CGPoint(x: x+r,y: y+r)))
                ctx.stroke(Path(ellipseIn: rect), with: .color(lavender.opacity(0.7)), lineWidth: 1)
                for i in 0..<5 {
                    let a = Double(i) * 2 * Double.pi / 5
                    let hx = x + CGFloat(cos(a))*r*0.56
                    let hy = y + CGFloat(sin(a))*r*0.56
                    ctx.fill(Path(ellipseIn: CGRect(x: hx-r*0.22,y: hy-r*0.22,width: r*0.44,height: r*0.44)), with: .color(Color.black.opacity(0.85)))
                }
                ctx.fill(Path(ellipseIn: CGRect(x: x-2,y: y-2,width: 4,height: 4)), with: .color(lavender))
            }
            if projector {
                var beam = Path()
                beam.move(to: CGPoint(x: 57,y: 43))
                beam.addLine(to: CGPoint(x: 128,y: 12))
                beam.addLine(to: CGPoint(x: 128,y: 70))
                beam.closeSubpath()
                ctx.fill(beam, with: .linearGradient(Gradient(colors: [lavender.opacity(0.7), .clear]), startPoint: CGPoint(x: 57,y: 43), endPoint: CGPoint(x: 128,y: 43)))
                ctx.fill(Path(roundedRect: CGRect(x: 15,y: 33,width: 42,height: 31),cornerRadius: 5), with: .color(Color.black.opacity(0.9)))
                ctx.stroke(Path(roundedRect: CGRect(x: 15,y: 33,width: 42,height: 31),cornerRadius: 5), with: .color(lavender.opacity(0.5)), lineWidth: 1)
                reel(23, 23, 16)
                reel(49, 18, 14)
            } else {
                reel(72, 37, 34)
                reel(45, 40, 27)
            }
        }
    }

    private func communityPill(_ title: String, selected: Bool = false, icon: String? = nil, highlighted: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon) }
                Text(title)
            }
                .font(.caption.weight(.medium))
                .padding(.horizontal, 11)
                .frame(minHeight: 44)
                .foregroundStyle(selected ? Color.white : FilmilaColors.textPrimary)
                .background(selected ? FilmilaColors.primaryActionFill : FilmilaColors.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(highlighted ? FilmilaColors.accent : FilmilaColors.cardBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func featuredFilmTitle(_ title: String) -> some View {
        // Split only an explicitly parenthesized Arabic translation; preserve other titles.
        let pattern = #"^\s*(.+?)\s*\(([\p{Arabic}][^()]*)\)\s*(.*)$"#
        let match = try? NSRegularExpression(pattern: pattern).firstMatch(in: title, range: NSRange(title.startIndex..., in: title))
        let parts: (String, String)? = match.flatMap { result in
            guard let first = Range(result.range(at: 1), in: title),
                  let second = Range(result.range(at: 2), in: title),
                  let tail = Range(result.range(at: 3), in: title) else { return nil }
            let suffix = String(title[tail]).trimmingCharacters(in: .whitespacesAndNewlines)
            return (String(title[first]), String(title[second]) + (suffix.isEmpty ? "" : " " + suffix))
        }
        return VStack(alignment: .leading, spacing: 4) {
            Text(parts?.0 ?? title)
                .font(.headline)
                .foregroundStyle(FilmilaColors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if let parts {
                Text(parts.1)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(FilmilaColors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var landing: some View {
        VStack(alignment: .leading, spacing: 20) {
            ZStack(alignment: .leading) {
                CachedAsyncImage(url: "https://k.top4top.io/p_3721l13w43.png")
                    .frame(height: 164).clipped()
                LinearGradient(
                    colors: [FilmilaColors.background.opacity(0.94), FilmilaColors.background.opacity(0.65), .clear],
                    startPoint: .leading, endPoint: .trailing
                )
                VStack(alignment: .leading, spacing: 8) {
                    Text("FILMILA SOCIAL").font(.caption.bold()).tracking(3).foregroundStyle(lavender)
                    Text(tr("مجتمع فلميلا", "Filmila Community")).font(.title.bold())
                    Text(tr("مساحة للنقاش ومشاركة الآراء واكتشاف الأفلام", "Discuss, share and discover films"))
                        .font(.subheadline).foregroundStyle(FilmilaColors.textSecondary)
                }.padding(18)
            }
            .frame(height: 164)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(FilmilaColors.cardBorder))

            Text(tr("وين تبي تروح؟", "Explore the community"))
                .font(.headline).foregroundStyle(FilmilaColors.textPrimary)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 11), GridItem(.flexible(), spacing: 11)], spacing: 11) {
                hubTile(tr("سوشل", "Social"), subtitle: tr("منشورات ومتابعات", "Posts and following"), icon: "bubble.left.and.bubble.right", target: .social)
                hubTile(tr("الأفلام", "Films"), subtitle: tr("اكتشف وشارك انطباعك", "Discover and discuss"), icon: "film", target: .cinema)
                hubTile(tr("نادي الأفلام", "Film Club"), subtitle: tr("انطباعات المشاهدين", "Viewer impressions"), icon: "person.3.fill", target: .films)
                hubTile(tr("النقاشات", "Discussions"), subtitle: tr("ساحات المجتمع", "Community rooms"), icon: "person.2", target: .discussions)
            }
            if !featuredMovies.isEmpty {
                HStack {
                    Button {
                        section = .cinema
                    } label: {
                        HStack(spacing: 5) {
                            Text(tr("عرض الكل", "View all"))
                            Image(systemName: "chevron.forward")
                        }
                        .font(.caption.weight(.medium)).foregroundStyle(lavender)
                    }.buttonStyle(.plain)
                    Spacer()
                    Text(tr("اختيارات الأسبوع", "Weekly picks"))
                        .font(.headline).foregroundStyle(FilmilaColors.textPrimary)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(featuredMovies) { movie in
                            Button {
                                section = .cinema
                            } label: {
                                SocialMoviePoster(url: socialPosterURL(movie.poster_key), title: movie.title,
                                                  subtitle: movie.release_year.map(String.init))
                                    .frame(width: 122)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func hubTile(_ name: String, subtitle: String, icon: String, target: Section) -> some View {
        Button {
            categoryID = nil
            section = target
            if target == .social { followingOnly = false; newestFirst = true }
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 23, weight: .regular))
                    .foregroundStyle(lavender)
                Text(name).font(.headline).foregroundStyle(FilmilaColors.textPrimary)
                Text(subtitle).font(.caption).foregroundStyle(FilmilaColors.textSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
            .padding(15)
            .background(FilmilaColors.surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(FilmilaColors.cardBorder))
        }.buttonStyle(.plain)
    }

    private var socialSpace: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 0) {
                feedTab(tr("الأحدث", "Latest"), selected: !followingOnly && newestFirst) {
                    followingOnly = false; newestFirst = true
                }
                feedTab(tr("أتابعهم", "Following"), selected: followingOnly) {
                    followingOnly = true
                    Task { await loadFollowing() }
                }
                
            }
            .padding(.vertical, 2)
            if followingOnly { followingDirectory } else { socialFeed }
        }
    }

    private func exploreFilterTitle(_ filter: ExploreFilter) -> String {
        switch filter {
        case .all: return tr("الكل", "All")
        case .posts: return tr("المنشورات", "Posts")
        case .accounts: return tr("الحسابات", "Accounts")
        case .movies: return tr("الأفلام", "Films")
        }
    }

    private var exploreSpace: some View {
        let query = exploreQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let members = socialMembers.filter { member in
            member.user_id != auth.session?.user.id &&
            (query.isEmpty || member.display_name.localizedCaseInsensitiveContains(query) || member.username.localizedCaseInsensitiveContains(query))
        }
        let posts = socialPosts.filter { query.isEmpty || $0.content.localizedCaseInsensitiveContains(query) }
        let movies = featuredMovies.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || ($0.title_en ?? "").localizedCaseInsensitiveContains(query) }
        return VStack(alignment: .leading, spacing: 12) {
            Text(tr("استكشف المجتمع", "Explore community")).font(.title.bold())
            Text(tr("اكتشف أفلامًا وأشخاصًا يشاركونك شغف السينما", "Discover films and people who share your passion for cinema"))
                .font(.subheadline).foregroundStyle(FilmilaColors.textSecondary)
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(FilmilaColors.textSecondary)
                TextField(tr("ابحث عن حساب، فيلم أو منشور", "Search accounts, films or posts"), text: $exploreQuery)
                    .focused($exploreFocused)
                    .preference(key: RootTabKeyboardFocusKey.self, value: exploreFocused)
                    .submitLabel(.search)
                    .onSubmit { exploreFocused = false }
                    .autocorrectionDisabled()
                if !exploreQuery.isEmpty {
                    Button { exploreQuery = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(FilmilaColors.textSecondary) }
                        .accessibilityLabel(tr("مسح البحث", "Clear search"))
                }
            }.padding(12).background(FilmilaColors.surface, in: RoundedRectangle(cornerRadius: 12))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ExploreFilter.allCases, id: \.self) { item in
                        communityPill(exploreFilterTitle(item), selected: exploreFilter == item) { exploreFilter = item }
                    }
                }.padding(.horizontal, 20).padding(.vertical, 6)
            }.padding(.horizontal, -20)
            if socialLoading && socialPosts.isEmpty { ProgressView().frame(maxWidth: .infinity) }
            if let socialError {
                Text(socialError).font(.caption).foregroundStyle(FilmilaColors.textSecondary)
                Button(tr("إعادة المحاولة", "Retry")) { Task { await loadSocial() } }
            }
            if exploreFilter == .all || exploreFilter == .movies {
                if !movies.isEmpty {
                    Text(tr("اختيارات الأسبوع", "Weekly picks")).font(.headline)
                    ForEach(movies) { movie in
                        NavigationLink { SocialCuratedMovieDetailView(movie: movie) } label: {
                            HStack(spacing: 12) {
                                CachedAsyncImage(url: socialPosterURL(movie.poster_key), contentMode: .fit)
                                    .frame(width: 64, height: 88).clipShape(RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(movie.title).font(.subheadline.bold()).foregroundStyle(FilmilaColors.textPrimary)
                                    if let year = movie.release_year { Text(String(year)).font(.caption).foregroundStyle(FilmilaColors.textSecondary) }
                                    Text(tr("استكشف الفيلم", "Explore film")).font(.caption.weight(.medium)).foregroundStyle(lavender)
                                }
                                Spacer()
                                Image(systemName: "chevron.forward").foregroundStyle(FilmilaColors.textSecondary)
                            }.padding(10).background(FilmilaColors.surface, in: RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain)
                    }
                } else if exploreFilter == .movies {
                    Text(tr("لا توجد اختيارات أسبوع مطابقة", "No matching weekly picks")).font(.subheadline).foregroundStyle(FilmilaColors.textSecondary)
                }
            }
            if exploreFilter == .all || exploreFilter == .accounts {
                if !members.isEmpty {
                    Text(tr("حسابات من المجتمع", "Community members")).font(.headline)
                    ForEach(Array(members.prefix(12)), id: \.user_id) { member in
                        Button { selectedSocialProfile = SocialProfileRoute(id: member.user_id) } label: {
                            HStack(spacing: 10) {
                                if let key = member.avatar_url {
                                    CachedAsyncImage(url: imageURL(key)).frame(width: 36, height: 36).clipShape(Circle())
                                } else {
                                    Image(systemName: "person.crop.circle.fill").font(.system(size: 36)).foregroundStyle(FilmilaColors.textSecondary)
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(member.display_name).font(.subheadline.bold()).foregroundStyle(FilmilaColors.textPrimary)
                                    Text("@" + member.username).font(.caption).foregroundStyle(FilmilaColors.textSecondary)
                                }
                                Spacer()
                                Text(tr("عرض الحساب", "View profile")).font(.caption.weight(.medium)).foregroundStyle(lavender)
                            }.padding(10).background(FilmilaColors.surface, in: RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain)
                    }
                } else if exploreFilter == .accounts {
                    Text(tr("لا توجد حسابات مطابقة", "No matching accounts")).font(.subheadline).foregroundStyle(FilmilaColors.textSecondary)
                }
            }
            if exploreFilter == .all || exploreFilter == .posts {
                if !posts.isEmpty {
                    Text(query.isEmpty ? tr("أحدث المنشورات", "Recent posts") : tr("نتائج المنشورات", "Matching posts")).font(.headline)
                    if let socialActionError { Text(socialActionError).font(.caption).foregroundStyle(FilmilaColors.textSecondary) }
                    ForEach(Array(posts.prefix(15))) { post in
                        socialPostCard(post)
                    }
                } else if exploreFilter == .posts && !socialLoading {
                    Text(tr("لا توجد منشورات مطابقة", "No matching posts")).font(.subheadline).foregroundStyle(FilmilaColors.textSecondary)
                }
            }
            if exploreFilter == .all && members.isEmpty && posts.isEmpty && movies.isEmpty && !socialLoading {
                Text(tr("لا توجد نتائج", "No results")).font(.subheadline).foregroundStyle(FilmilaColors.textSecondary)
            }
        }
    }

    private var followingDirectory: some View {
        LazyVStack(spacing: 10) {
            if auth.session == nil {
                Text(tr("سجل دخولك لعرض المتابعات", "Sign in to see following")).foregroundStyle(.secondary)
            } else if followingLoading {
                ProgressView().padding()
            } else if followError {
                Button(tr("تعذر تحميل المتابعات، حاول مجددًا", "Could not load following. Retry")) { Task { await loadFollowing() } }
            } else if followedMembers.isEmpty {
                Text(tr("الحسابات التي تتابعها ستظهر هنا", "Accounts you follow will appear here")).foregroundStyle(.secondary).padding()
            } else {
                ForEach(followedMembers, id: \.user_id) { member in
                    Button { selectedSocialProfile = SocialProfileRoute(id: member.user_id) } label: {
                        HStack(spacing: 12) {
                            if let key = member.avatar_url {
                                CachedAsyncImage(url: imageURL(key)).frame(width: 48, height: 48).clipShape(Circle())
                            } else {
                                Image(systemName: "person.crop.circle.fill").font(.system(size: 44)).foregroundStyle(lavender)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(member.display_name).font(.headline).foregroundStyle(FilmilaColors.textPrimary)
                                Text("@" + member.username).font(.subheadline).foregroundStyle(FilmilaColors.textSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.forward").foregroundStyle(FilmilaColors.textSecondary)
                        }.padding(14).background(FilmilaColors.surface, in: RoundedRectangle(cornerRadius: 14))
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    @MainActor private func refreshHub() async {
        async let discussions: Void = vm.load()
        async let social: Void = loadSocial()
        async let featured: Void = loadFeatured()
        _ = await (discussions, social, featured)
    }

    @MainActor private func loadFeatured() async {
        do {
            let rows: [SocialCuratedMovie] = try await client.from("social_movies")
                .select("id,title,title_en,poster_key,release_year,synopsis,director,genre,discussion_prompt,is_featured")
                .eq("is_published", value: true).eq("is_featured", value: true)
                .order("created_at", ascending: false).limit(8).execute().value
            guard !Task.isCancelled else { return }
            featuredMovies = rows
        } catch {
            // Keep previously loaded picks on a transient refresh failure.
        }
    }

    private func feedTab(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Text(title).font(.subheadline.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.white : FilmilaColors.textSecondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 11)
                    Rectangle().fill(selected ? FilmilaColors.accent : FilmilaColors.cardBorder).frame(height: 2)
            }.frame(maxWidth: .infinity)
        }.buttonStyle(.plain)
    }
    private struct FollowRow: Decodable { let following_id: UUID }
    @MainActor private func loadFollowing() async {
        guard !followingLoading else { return }
        followingLoading = true
        defer { followingLoading = false }
        followingIDs = []
        followedMembers = []
        followError = false
        guard let id = auth.session?.user.id else { return }
        do {
            let rows: [FollowRow] = try await client.from("social_follows").select("following_id").eq("follower_id", value: id.uuidString).execute().value
            let blocked = try await ForumSafetyService.shared.hiddenAuthors()
            followingIDs = Set(rows.map { $0.following_id }).subtracting(blocked)
            if !followingIDs.isEmpty {
                followedMembers = try await client.from("social_profiles").select("user_id,username,display_name,avatar_url").in("user_id", values: followingIDs.map { $0.uuidString }).order("display_name", ascending: true).execute().value
            }
        } catch { followError = true }
    }
    private var visibleSocialPosts: [SocialPost] {
        let rows = followingOnly ? socialPosts.filter { followingIDs.contains($0.user_id) } : socialPosts
        return newestFirst ? rows : Array(rows.reversed())
    }
    private func postDate(_ raw: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: raw) ?? ISO8601DateFormatter().date(from: raw)
    }
    private struct SocialPost: Decodable, Identifiable {
        let id: UUID
        let user_id: UUID
        let content: String
        let created_at: String
        let image_keys: [String]?
        let movie_id: UUID?
        let film_id: Int?
    }
    private struct SocialMember: Decodable {
        let user_id: UUID
        let username: String
        let display_name: String
        let avatar_url: String?
    }
    private func imageURL(_ key: String) -> String? {
        var parts = URLComponents(string: "https://social.filmila.com/api/social-image")
        parts?.queryItems = [URLQueryItem(name: "key", value: key)]
        return parts?.url?.absoluteString
    }
    @MainActor private func loadSocial() async {
        socialGeneration += 1
        let generation = socialGeneration
        let viewer = auth.session?.user.id
        socialLoading = true
        defer { if generation == socialGeneration { socialLoading = false } }
        do {
            async let postRows: [SocialPost] = client.from("social_posts")
                .select("id,user_id,content,created_at,image_keys,movie_id,film_id").order("created_at", ascending: false).limit(50).execute().value
            async let hiddenAuthors = ForumSafetyService.shared.hiddenAuthors()
            let (rows, hidden) = try await (postRows, hiddenAuthors)
            guard generation == socialGeneration, viewer == auth.session?.user.id, !Task.isCancelled else { return }
            let visible = rows.filter { !hidden.contains($0.user_id) }
            let ids = Array(Set(visible.map { $0.user_id.uuidString }))
            let movieIDs = Array(Set(visible.compactMap { $0.movie_id?.uuidString }))
            let filmIDs = Array(Set(visible.compactMap { $0.film_id }))
            async let memberRows = fetchSocialMembers(ids)
            async let movieRows = fetchLinkedMovies(movieIDs)
            async let filmRows = fetchLinkedFilms(filmIDs)
            let (members, movies, films) = try await (memberRows, movieRows, filmRows)
            guard generation == socialGeneration, viewer == auth.session?.user.id, !Task.isCancelled else { return }
            socialBlocked = hidden
            linkedMovies = movies
            linkedFilms = films
            socialMembers = members.filter { !hidden.contains($0.user_id) }
            feedSnapshots = [:]
            feedFallbackIDs = []
            engagementRevision += 1
            socialPosts = visible
            socialError = nil
        } catch {
            guard generation == socialGeneration, viewer == auth.session?.user.id, !Task.isCancelled else { return }
            socialError = tr("تعذر تحميل منشورات سوشل", "Could not load Social posts")
        }
    }
    private func fetchSocialMembers(_ ids: [String]) async throws -> [SocialMember] {
        guard !ids.isEmpty else { return [] }
        return try await client.from("social_profiles")
            .select("user_id,username,display_name,avatar_url").in("user_id", values: ids).execute().value
    }

    private func fetchLinkedMovies(_ ids: [String]) async -> [SocialCuratedMovie] {
        guard !ids.isEmpty else { return [] }
        return (try? await client.from("social_movies")
            .select("id,title,title_en,poster_key,release_year,synopsis,director,genre,discussion_prompt,is_featured")
            .eq("is_published", value: true).in("id", values: ids).execute().value) ?? []
    }

    private func fetchLinkedFilms(_ ids: [Int]) async -> [SocialAvailableFilm] {
        guard !ids.isEmpty else { return [] }
        return (try? await client.from("film_catalog")
            .select("id,title,thumbnail_url,filmmaker,genre")
            .eq("status", value: "approved").in("id", values: ids.map { String($0) }).execute().value) ?? []
    }

    private var engagementRequest: FeedEngagementRequest {
        let ids: [UUID]
        if section == .explore, exploreFilter == .all || exploreFilter == .posts {
            let query = exploreQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            ids = socialPosts.filter { query.isEmpty || $0.content.localizedCaseInsensitiveContains(query) }
                .prefix(15).map(\.id)
        } else if (section == nil || section == .social) && !followingOnly {
            ids = visibleSocialPosts.prefix(visibleLimit).map(\.id)
        } else {
            ids = []
        }
        return FeedEngagementRequest(ids: ids, viewer: auth.session?.user.id, revision: engagementRevision)
    }

    private func feedEngagement(for id: UUID) -> FeedEngagementState {
        if let snapshot = feedSnapshots[id] { return .ready(snapshot) }
        return feedFallbackIDs.contains(id) ? .fallback : .pending
    }

    @MainActor private func storeEngagement(_ snapshot: SocialEngagementBatch.Snapshot, for id: UUID, viewer: UUID?) {
        guard viewer == auth.session?.user.id, socialPosts.contains(where: { $0.id == id }) else { return }
        feedSnapshots[id] = snapshot
        feedFallbackIDs.remove(id)
    }

    @MainActor private func loadFeedEngagement(_ request: FeedEngagementRequest) async {
        let missing = request.ids.filter { feedSnapshots[$0] == nil && !feedFallbackIDs.contains($0) }
        for start in stride(from: 0, to: missing.count, by: 15) {
            guard request == engagementRequest, !Task.isCancelled else { return }
            let ids = Array(missing[start..<min(start + 15, missing.count)])
            let values = ids.map(\.uuidString)
            do {
                // Exact total detects server row caps. The fallback retains per-post semantics.
                async let likes: PostgrestResponse<[SocialEngagementBatch.Row]> = client.from("social_post_likes")
                    .select("post_id,user_id", count: .exact).in("post_id", values: values).limit(1000).execute()
                async let replies: PostgrestResponse<[SocialEngagementBatch.Row]> = client.from("social_post_replies")
                    .select("post_id,user_id", count: .exact).in("post_id", values: values)
                    .order("created_at", ascending: true).order("id", ascending: true).limit(1000).execute()
                let (likeResponse, replyResponse) = try await (likes, replies)
                guard request == engagementRequest, !Task.isCancelled else { return }
                if let snapshots = SocialEngagementBatch.assemble(ids: ids, likes: likeResponse.value,
                    replies: replyResponse.value, expectedLikes: likeResponse.count, expectedReplies: replyResponse.count) {
                    for (id, snapshot) in snapshots where feedSnapshots[id] == nil {
                        feedSnapshots[id] = snapshot
                    }
                } else {
                    feedFallbackIDs.formUnion(ids.filter { feedSnapshots[$0] == nil })
                }
            } catch {
                guard request == engagementRequest, !Task.isCancelled else { return }
                feedFallbackIDs.formUnion(ids.filter { feedSnapshots[$0] == nil })
            }
        }
    }

    private var socialFeed: some View {
        LazyVStack(spacing: 8) {
            if socialLoading && socialPosts.isEmpty { ProgressView() }
            if let socialError {
                Text(socialError).foregroundStyle(FilmilaColors.textSecondary)
                Button(tr("إعادة المحاولة", "Retry")) { Task { await loadSocial() } }
            } else if socialPosts.isEmpty && !socialLoading {
                Text(tr("كن أول من يشارك", "Be the first to post")).foregroundStyle(FilmilaColors.textSecondary).padding()
            }
            if followingOnly && visibleSocialPosts.isEmpty && !socialLoading {
                Text(followError ? tr("تعذر تحميل المتابعات", "Could not load following") : auth.session == nil ? tr("سجل دخولك لعرض المتابعات", "Sign in to see following") : tr("لا توجد منشورات للحسابات التي تتابعها", "No posts from accounts you follow"))
                    .font(.subheadline).foregroundStyle(FilmilaColors.textSecondary).padding()
            }
            if let socialActionError { Text(socialActionError).font(.caption).foregroundStyle(FilmilaColors.textSecondary) }
            ForEach(Array(visibleSocialPosts.prefix(visibleLimit))) { post in
                socialPostCard(post)
            }
            if visibleSocialPosts.count > visibleLimit {
                Button(tr("عرض المزيد", "Show more")) { visibleLimit += 15 }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(lavender).padding(16)
            }
        }
    }
    @State private var selectedPostID: UUID?
    @State private var detailFilm: SocialAvailableFilm?

    private func socialPostCard(_ post: SocialPost, detail: Bool = false) -> some View {
        let member = socialMembers.first { $0.user_id == post.user_id }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button { selectedSocialProfile = SocialProfileRoute(id: post.user_id) } label: {
                    if let url = post.user_id == auth.session?.user.id ? auth.displayAvatarURL : socialPosterURL(member?.avatar_url) {
                        CachedAsyncImage(url: url, placeholderSymbol: "person.crop.circle.fill").frame(width: 36, height: 36).clipShape(Circle())
                    } else { Image(systemName: "person.crop.circle.fill").font(.system(size: 36)).foregroundStyle(lavender) }
                }.buttonStyle(.plain).accessibilityLabel(tr("عرض الحساب", "View profile"))
                VStack(alignment: .leading, spacing: 3) {
                    Button {
                        selectedSocialProfile = SocialProfileRoute(id: post.user_id)
                    } label: {
                        Text(member?.display_name ?? tr("عضو فلميلا", "Filmila member")).font(.subheadline.bold()).foregroundStyle(FilmilaColors.textPrimary)
                    }.buttonStyle(.plain)
                    HStack(spacing: 5) {
                        if let member { Text("@" + member.username).environment(\.layoutDirection, .leftToRight) }
                        if let date = postDate(post.created_at) { Text("·"); Text(date, style: .relative) }
                    }.font(.caption).foregroundStyle(FilmilaColors.textSecondary)
                }
                Spacer()
                postMenu(post)
            }
            if detail {
                Text(post.content).font(.body).lineSpacing(4).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Button { selectedPostID = post.id } label: {
                    Text(post.content).font(.body).lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .foregroundStyle(FilmilaColors.textPrimary)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if let movie = linkedMovies.first(where: { $0.id == post.movie_id }) {
                NavigationLink {
                    SocialCuratedMovieDetailView(movie: movie)
                } label: {
                    HStack(spacing: 12) {
                        CachedAsyncImage(url: socialPosterURL(movie.poster_key), contentMode: .fit)
                            .frame(width: 40, height: 60).clipShape(RoundedRectangle(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(tr("انطباع عن فيلم", "Film impression")).font(.caption).foregroundStyle(FilmilaColors.textSecondary)
                            Text(movie.title).font(.subheadline.bold()).foregroundStyle(FilmilaColors.textPrimary)
                            if let year = movie.release_year { Text(String(year)).font(.caption).foregroundStyle(FilmilaColors.textSecondary) }
                        }
                        Spacer()
                        Image(systemName: "chevron.forward").foregroundStyle(FilmilaColors.textSecondary)
                    }.padding(10).background(FilmilaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(FilmilaColors.cardBorder, lineWidth: 1))
                }.buttonStyle(.plain)
            } else if let filmID = post.film_id {
                NavigationLink {
                    FilmDetailView(filmId: filmID, container: container)
                } label: {
                    if let film = (detail && detailFilm?.id == filmID ? detailFilm : linkedFilms.first(where: { $0.id == filmID })) {
                        HStack(spacing: 12) {
                            CachedAsyncImage(url: film.thumbnail_url, contentMode: .fit)
                                .frame(width: detail ? 64 : 44, height: detail ? 96 : 66).clipShape(RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 5) {
                                Text(tr("انطباع عن فيلم", "Film impression")).font(.caption).foregroundStyle(FilmilaColors.textSecondary)
                                Text(film.title).font(.headline).foregroundStyle(FilmilaColors.textPrimary)
                                Text(tr("تفاصيل الفيلم", "Film details")).font(.caption).foregroundStyle(lavender)
                            }
                            Spacer()
                            Image(systemName: "chevron.forward").foregroundStyle(lavender)
                        }.padding(10).background(FilmilaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 10))
                    } else {
                        Label(tr("انطباع عن فيلم متاح على فلميلا", "Filmila film impression"), systemImage: "film")
                            .font(.caption).foregroundStyle(lavender)
                    }
                }.buttonStyle(.plain)
            }
            ForEach(Array((post.image_keys ?? []).enumerated()), id: \.offset) { entry in
                SocialPostImage(url: imageURL(entry.element))
            }
            if !detail {
            HStack {
                NativeSocialEngagement(postID: post.id, blocked: socialBlocked, onOpen: { selectedPostID = post.id },
                    feedState: feedEngagement(for: post.id),
                    onSnapshot: { snapshot, viewer in storeEngagement(snapshot, for: post.id, viewer: viewer) })
                ShareLink(item: post.content) {
                    Image(systemName: "square.and.arrow.up").font(.subheadline)
                        .foregroundStyle(FilmilaColors.textSecondary).frame(width: 44, height: 44)
                }.accessibilityLabel(tr("مشاركة", "Share"))
            }
            }
        }.padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(FilmilaColors.surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(FilmilaColors.cardBorder))
    }
    private func postMenu(_ post: SocialPost) -> some View {
        Menu {
            if auth.session?.user.id == post.user_id {
                Button {
                    editDraft = post.content
                    editError = nil
                    editingPost = post
                } label: { Label(tr("تعديل المنشور", "Edit post"), systemImage: "pencil") }
                    .disabled(postMutationBusy)
                Button(role: .destructive) { deletingPost = post } label: {
                    Label(tr("حذف المنشور", "Delete post"), systemImage: "trash")
                }.disabled(postMutationBusy)
            }
            if let uid = auth.session?.user.id, uid != post.user_id {
                Menu(tr("إبلاغ", "Report")) {
                    ForEach(["spam", "abuse", "harassment", "copyright", "other"], id: \.self) { reason in
                        Button(reportTitle(reason)) { Task { await reportSocial(post.id, reason: reason) } }
                    }
                }
                Button(role: .destructive) { Task { await blockSocial(post.user_id) } } label: {
                    Label(tr("حظر الحساب", "Block account"), systemImage: "hand.raised")
                }
            }
            Button { UIPasteboard.general.string = post.content } label: { Label(tr("نسخ النص", "Copy text"), systemImage: "doc.on.doc") }
            ShareLink(item: post.content) { Label(tr("مشاركة", "Share"), systemImage: "square.and.arrow.up") }
        } label: { Image(systemName: "ellipsis").foregroundStyle(FilmilaColors.textSecondary).frame(width: 44, height: 44) }
        .accessibilityLabel(Text(String(localized: "post_actions")))
    }

    @MainActor private func deleteSocialPost(_ post: SocialPost) async {
        guard !postMutationBusy, auth.session?.user.id == post.user_id else { return }
        postMutationBusy = true
        defer { postMutationBusy = false }
        socialActionError = nil
        do {
            let uid = try await client.auth.session.user.id
            guard uid == post.user_id else { return }
            struct Deleted: Decodable { let id: UUID }
            let rows: [Deleted] = try await client.from("social_posts").delete()
                .eq("id", value: post.id.uuidString).eq("user_id", value: uid.uuidString)
                .select("id").execute().value
            guard rows.count == 1, rows.first?.id == post.id else {
                socialActionError = tr("تعذر حذف المنشور", "Could not delete post")
                return
            }
            socialPosts.removeAll { $0.id == post.id }
            await loadSocial()
        } catch { socialActionError = tr("تعذر حذف المنشور، حاول مجددًا", "Could not delete post. Retry.") }
    }

    @MainActor private func updateSocialPost(_ post: SocialPost) async {
        let content = editDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !postMutationBusy, auth.session?.user.id == post.user_id,
              !content.isEmpty, content.count <= 2000 else { return }
        postMutationBusy = true
        defer { postMutationBusy = false }
        editError = nil
        do {
            let uid = try await client.auth.session.user.id
            guard uid == post.user_id else { return }
            struct Change: Encodable { let content: String }
            let rows: [SocialPost] = try await client.from("social_posts").update(Change(content: content))
                .eq("id", value: post.id.uuidString).eq("user_id", value: uid.uuidString)
                .select("id,user_id,content,created_at,image_keys,movie_id,film_id").execute().value
            guard rows.count == 1, let updated = rows.first, updated.id == post.id else {
                editError = tr("تعذر حفظ التعديل", "Could not save changes")
                return
            }
            if let index = socialPosts.firstIndex(where: { $0.id == post.id }) { socialPosts[index] = updated }
            editingPost = nil
            await loadSocial()
        } catch { editError = tr("تعذر حفظ التعديل، حاول مجددًا", "Could not save changes. Retry.") }
    }

    private func reportTitle(_ reason: String) -> String {
        switch reason {
        case "spam": return tr("محتوى مزعج", "Spam")
        case "abuse": return tr("إساءة", "Abuse")
        case "harassment": return tr("مضايقة", "Harassment")
        case "copyright": return tr("حقوق النشر", "Copyright")
        default: return tr("سبب آخر", "Other")
        }
    }
    @MainActor private func reportSocial(_ post: UUID, reason: String) async {
        guard let uid = auth.session?.user.id else { return }
        struct Report: Encodable { let post_id: UUID; let reporter_id: UUID; let reason: String }
        do {
            try await client.from("social_post_reports").insert(Report(post_id: post, reporter_id: uid, reason: reason)).execute()
            socialActionError = tr("تم إرسال البلاغ", "Report submitted")
        } catch { socialActionError = tr("تعذر إرسال البلاغ أو سبق الإبلاغ", "Report failed or already submitted") }
    }
    @MainActor private func blockSocial(_ user: UUID) async {
        guard let uid = auth.session?.user.id, uid != user else { return }
        struct Block: Encodable { let blocker_id: UUID; let blocked_id: UUID }
        do {
            try await client.from("social_user_blocks").insert(Block(blocker_id: uid, blocked_id: user)).execute()
            socialBlocked.insert(user)
            socialPosts.removeAll { $0.user_id == user }
            socialMembers.removeAll { $0.user_id == user }
            followedMembers.removeAll { $0.user_id == user }
            followingIDs.remove(user)
            await vm.reloadPosts()
        } catch { socialActionError = tr("تعذر حظر الحساب", "Could not block account") }
    }
    private func openComposer() {
        if auth.session == nil, embeddedInTab {
            shellNavigation.presentLogin()
            return
        }
        publishError = nil
        postNotice = nil
        needsProfile = false
        profileChecked = false
        primaryName = nil; existingSocialName = nil
        let viewer = auth.session?.user.id
        if composerViewer != viewer {
            draft = ""; photo = nil; photoData = nil; photoPreview = nil; preparedPhotoItem = nil
            uploadedPhotoKey = nil; handle = ""
        }
        composerViewer = viewer
        composing = true
    }

    @MainActor private func checkComposerProfile() async {
        guard let viewer = composerViewer, viewer == auth.session?.user.id, !profileCheckLoading else { return }
        profileCheckLoading = true
        profileChecked = false
        publishError = nil
        defer { profileCheckLoading = false }
        do {
            let profiles: [SocialMember] = try await client.from("social_profiles")
                .select("user_id,username,display_name,avatar_url").eq("user_id", value: viewer.uuidString).limit(1).execute().value
            guard !Task.isCancelled, viewer == auth.session?.user.id, viewer == composerViewer else { return }
            let name: String?
            if profiles.isEmpty {
                name = try await PrimarySocialIdentity.read(viewer, client: client)
            } else {
                // A failed primary lookup must not prevent existing members from posting.
                name = try? await PrimarySocialIdentity.read(viewer, client: client)
            }
            guard !Task.isCancelled, viewer == auth.session?.user.id, viewer == composerViewer else { return }
            primaryName = name
            existingSocialName = profiles.first?.display_name
            needsProfile = profiles.isEmpty
            profileChecked = true
        } catch {
            guard !Task.isCancelled, viewer == auth.session?.user.id else { return }
            publishError = tr("تعذر التحقق من حساب المجتمع. أعد المحاولة.", "Could not check your community profile. Please retry.")
        }
    }

    @MainActor private func adoptComposerName() async {
        guard !publishing, !identitySaving, let viewer = composerViewer,
              viewer == auth.session?.user.id, let old = existingSocialName,
              let name = primaryName, old != name else { return }
        identitySaving = true
        defer { identitySaving = false }
        publishError = nil
        do {
            try await PrimarySocialIdentity.adopt(viewer: viewer, old: old, proposed: name, client: client)
            guard viewer == auth.session?.user.id, viewer == composerViewer else { return }
            existingSocialName = name
            await loadSocial()
        } catch {
            guard viewer == auth.session?.user.id, viewer == composerViewer else { return }
            await checkComposerProfile()
            publishError = tr("تعذر اعتماد الاسم. تحقق من بيانات حسابك وحاول مجددًا.", "Could not adopt the name. Check your account and retry.")
        }
    }

    @MainActor private func preparePhoto(_ item: PhotosPickerItem?) async {
        guard !Task.isCancelled, item == photo else { return }
        uploadedPhotoKey = nil
        photoData = nil
        photoPreview = nil
        preparedPhotoItem = nil
        photoLoading = item != nil
        defer { if photo == item { photoLoading = false } }
        guard let item else { return }
        do {
            guard let original = try await item.loadTransferable(type: Data.self) else {
                throw URLError(.cannotDecodeContentData)
            }
            try Task.checkCancellation()
            let compressed = await Task.detached(priority: .userInitiated) {
                guard let source = CGImageSourceCreateWithData(original as CFData, nil) else { return nil as Data? }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1600
                ]
                guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
                let image = UIImage(cgImage: thumbnail)
                for quality in [0.8, 0.65, 0.5] as [CGFloat] {
                    if let result = image.jpegData(compressionQuality: quality), result.count <= 3_500_000 {
                        return result
                    }
                }
                return nil
            }.value
            guard !Task.isCancelled, photo == item else { return }
            guard let compressed else { throw URLError(.cannotDecodeContentData) }
            photoData = compressed
            photoPreview = UIImage(data: compressed)
            preparedPhotoItem = item
            publishError = nil
        } catch {
            guard !Task.isCancelled, photo == item else { return }
            publishError = tr("تعذر تجهيز الصورة، اختر صورة أخرى", "Could not prepare photo. Choose another image.")
        }
    }

    private var composer: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if auth.session == nil {
                        Text(tr("سجل دخولك بحساب فلميلا أولاً", "Sign in to Filmila first"))
                    } else {
                        if profileCheckLoading {
                            ProgressView(tr("جارٍ التحقق من حساب المجتمع", "Checking your community profile"))
                        } else if !profileChecked {
                            Button(tr("إعادة التحقق من الحساب", "Retry profile check")) {
                                Task { await checkComposerProfile() }
                            }.frame(minHeight: 44)
                        }
                        if needsProfile && profileChecked {
                            Text(tr("المشاركة بحساب فلميلا", "Post with your Filmila account")).font(.headline)
                            if let primaryName {
                                Text(primaryName).font(.headline)
                                Text(tr("سيظهر اسم حسابك الأساسي للآخرين. اختر معرّفًا عامًا فقط.", "Your primary account name will be public. Choose only a public handle."))
                                    .font(.caption).foregroundStyle(FilmilaColors.textSecondary)
                                TextField(tr("اسم المستخدم", "Username"), text: $handle).textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
                                    .disabled(publishing)
                                Text(tr("اسم المستخدم: 3–20 حرفًا إنجليزيًا أو رقمًا أو _، ويبدأ بحرف.", "Username: 3–20 English letters, numbers or _, starting with a letter."))
                                    .font(.caption).foregroundStyle(FilmilaColors.textSecondary)
                            } else {
                                Text(tr("حدّث اسمك الأساسي أولًا (1–40 حرفًا دون بريد إلكتروني)، ثم أعد التحقق.", "Set your primary name first (1–40 characters, not an email), then retry."))
                                    .font(.caption).foregroundStyle(FilmilaColors.textSecondary)
                                Button(tr("إعادة التحقق", "Retry")) { Task { await checkComposerProfile() } }
                            }
                        } else if profileChecked, let old = existingSocialName, let primaryName, old != primaryName {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(tr("وحّد اسم حسابك", "Unify your account name")).font(.headline)
                                Text(tr("اسم المجتمع الحالي: ", "Current community name: ") + old)
                                Text(tr("الاسم الأساسي الذي سيظهر للآخرين: ", "Primary name that will become public: ") + primaryName)
                                Text(tr("يمكنك الاستمرار باسمك الحالي حتى تؤكد. لا يتغير معرّفك أو منشوراتك.", "Keep your current name until you confirm. Your handle and posts will not change."))
                                    .font(.caption).foregroundStyle(FilmilaColors.textSecondary)
                                Button(tr("أوافق على عرض اسمي الأساسي", "Confirm and publish my primary name")) {
                                    Task { await adoptComposerName() }
                                }.disabled(identitySaving || publishing)
                                if identitySaving { ProgressView() }
                            }.padding(12).background(FilmilaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 12))
                        }
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 10) {
                                CachedAsyncImage(url: auth.displayAvatarURL, placeholderSymbol: "person.crop.circle.fill")
                                    .frame(width: 36, height: 36).clipShape(Circle())
                                if let name = existingSocialName ?? primaryName { Text(name).font(.filmilaBodyMedium) }
                            }
                            VStack(alignment: .leading, spacing: 8) {
                                TextField("", text: $draft,
                                    prompt: Text(tr("ما الذي تريد مشاركته مع المجتمع؟", "What would you like to share?")).foregroundColor(FilmilaColors.textSecondary), axis: .vertical)
                                    .textFieldStyle(.plain).font(.filmilaBody)
                                    .lineLimit(7...14).disabled(publishing)
                                    .accessibilityLabel(tr("نص المنشور", "Post text"))
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                            .background(FilmilaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 18))
                            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(FilmilaColors.cardBorder))
                        }
                        HStack {
                            PhotosPicker(selection: $photo, matching: .images) {
                                Label(tr("إضافة صورة", "Add photo"), systemImage: "photo")
                                    .foregroundStyle(FilmilaColors.accent)
                                    .frame(minHeight: 44)
                            }
                            .disabled(publishing)
                            Spacer()
                            Text("\(draft.count)/2000")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(draft.count > 2000 ? FilmilaColors.destructive : FilmilaColors.textSecondary)
                        }
                        if photoLoading {
                            ProgressView(tr("جاري تجهيز الصورة", "Preparing photo"))
                        }
                        if let photoPreview {
                            Image(uiImage: photoPreview).resizable().scaledToFit()
                                .frame(maxWidth: .infinity, maxHeight: 220)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .accessibilityLabel(tr("معاينة الصورة", "Photo preview"))
                        }
                        if photo != nil {
                            Button(tr("إزالة الصورة", "Remove photo")) {
                                photo = nil; self.photoData = nil; photoPreview = nil; preparedPhotoItem = nil; uploadedPhotoKey = nil; photoLoading = false; publishError = nil
                            }.disabled(publishing)
                        }
                    }
                    if let publishError { Text(publishError).font(.caption).foregroundStyle(FilmilaColors.destructive) }
                }
                .padding(20)
                .frame(maxWidth: 650)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(FilmilaColors.background)
            .navigationTitle(tr("منشور جديد", "New post")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("إلغاء", "Cancel")) { composing = false }.disabled(publishing || identitySaving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button { Task { await publish() } } label: {
                        if publishing { ProgressView().tint(FilmilaColors.accent) }
                        else { Text(tr("نشر", "Post")) }
                    }
                        .accessibilityLabel(tr("نشر", "Post"))
                        .disabled(!canPublishPost)
                }
            }.interactiveDismissDisabled(publishing || identitySaving)
        }
        .tint(FilmilaColors.accent)
        .task { await checkComposerProfile() }
        .onChange(of: auth.session?.user.id) { _ in composing = false }
    }

    private var validComposerProfile: Bool {
        guard needsProfile else { return true }
        let username = handle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return primaryName != nil
            && username.range(of: "^[a-z][a-z0-9_]{2,19}$", options: .regularExpression) != nil
    }

    private var canPublishPost: Bool {
        !publishing && !identitySaving && !photoLoading && profileChecked && !profileCheckLoading
            && composerViewer != nil && composerViewer == auth.session?.user.id && validComposerProfile
            && (photo == nil || (photoData != nil && photo == preparedPhotoItem))
            && draft.count <= 2000
            && (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (photo != nil && photoData != nil))
    }

    @MainActor private func publish() async {
        let content = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canPublishPost, let viewer = composerViewer else { return }
        let preparedPhoto = photo == nil ? nil : photoData
        publishing = true
        defer { publishing = false }
        publishError = nil
        var failureMessage = tr("تعذر التحقق من حساب المجتمع. حاول مرة أخرى.", "Could not verify the community profile. Please retry.")
        do {
            let session = try await client.auth.session
            let id = session.user.id
            guard id == viewer, id == auth.session?.user.id else { return }
            let profiles: [SocialMember] = try await client.from("social_profiles").select("user_id,username,display_name,avatar_url").eq("user_id", value: id.uuidString).limit(1).execute().value
            guard id == auth.session?.user.id else { return }
            if !profiles.isEmpty && needsProfile {
                // A different client may have provisioned this account while the composer was open.
                await checkComposerProfile()
                return
            }
            if profiles.isEmpty {
                if !needsProfile { await checkComposerProfile(); return }
                let username = handle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                // Re-read the exact primary row before making the name public; no email fallback.
                let latestName = try await PrimarySocialIdentity.read(id, client: client)
                guard viewer == auth.session?.user.id, viewer == composerViewer else { return }
                guard let name = latestName, name == primaryName else {
                    primaryName = latestName
                    publishError = tr("تغيّر اسم حسابك الأساسي. راجع الاسم الظاهر قبل النشر.", "Your primary name changed. Review the displayed name before posting.")
                    return
                }
                guard username.range(of: "^[a-z][a-z0-9_]{2,19}$", options: .regularExpression) != nil else {
                    publishError = tr("تحقق من الاسم واسم المستخدم", "Check your name and username"); return
                }
                struct Profile: Encodable { let user_id: UUID; let username: String; let display_name: String }
                failureMessage = tr("تعذر إنشاء ملف المجتمع. تحقق من توفر اسم المستخدم وحاول مرة أخرى.", "Could not create the community profile. Check username availability and retry.")
                try CommentWriteIdentity.require(expected: viewer, actual: try await client.auth.session.user.id)
                try await client.from("social_profiles").insert(Profile(user_id: id, username: username, display_name: name)).execute()
            }
            guard viewer == auth.session?.user.id else { return }
            needsProfile = false
            var keys: [String] = []
            if let key = uploadedPhotoKey, preparedPhoto != nil {
                keys = [key]
            } else if let data = preparedPhoto {
                failureMessage = tr("تعذر رفع الصورة. لم يُنشر المنشور، ويمكنك إعادة المحاولة.", "Could not upload the photo. The post was not sent; you can retry.")
                guard data.count <= 3_500_000 else {
                    publishError = tr("الصورة كبيرة أو غير صالحة", "Image too large or invalid"); return
                }
                let boundary = UUID().uuidString
                guard let uploadURL = URL(string: "https://social.filmila.com/api/social-image") else { throw URLError(.badURL) }
                var request = URLRequest(url: uploadURL, timeoutInterval: 30)
                request.httpMethod = "POST"
                request.setValue("Bearer " + session.accessToken, forHTTPHeaderField: "Authorization")
                request.setValue("multipart/form-data; boundary=" + boundary, forHTTPHeaderField: "Content-Type")
                var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"kind\"\r\n\r\nposts\r\n--\(boundary)\r\nContent-Disposition: form-data; name=\"image\"; filename=\"photo.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n".utf8)
                body.append(data)
                body.append(Data("\r\n--\(boundary)--\r\n".utf8))
                request.httpBody = body
                let (response, metadata) = try await URLSession.shared.data(for: request)
                guard let http = metadata as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
                struct Uploaded: Decodable { let key: String }
                let key = try JSONDecoder().decode(Uploaded.self, from: response).key
                guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw URLError(.badServerResponse) }
                guard viewer == auth.session?.user.id else { return }
                uploadedPhotoKey = key
                keys = [key]
            }
            guard viewer == auth.session?.user.id else { return }
            failureMessage = tr("تعذر تأكيد النشر. تحقق من أحدث المنشورات قبل إعادة المحاولة.", "Could not confirm publication. Check the latest posts before retrying.")
            struct NewPost: Encodable { let user_id: UUID; let content: String; let image_keys: [String] }
            try await client.from("social_posts").insert(NewPost(user_id: id, content: content, image_keys: keys)).execute()
            guard viewer == auth.session?.user.id else { return }
            draft = ""; photo = nil; photoData = nil; photoPreview = nil; preparedPhotoItem = nil; uploadedPhotoKey = nil; composing = false
            newestFirst = true
            followingOnly = false
            postNotice = tr("تم نشر مشاركتك بنجاح", "Your post was published.")
            await loadSocial()
        } catch {
            guard viewer == auth.session?.user.id else { return }
            publishError = failureMessage
        }
    }

    private func shortcut(_ title: String, icon: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 21))
                Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(selected ? lavender : FilmilaColors.textPrimary)
            .frame(maxWidth: .infinity).frame(height: 58)
            .background(selected ? lavender.opacity(0.12) : FilmilaColors.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(FilmilaColors.cardBorder))
        }.buttonStyle(.plain)
    }

    private func entry(_ target: Section, title: String, subtitle: String, image: String) -> some View {
        Button {
            categoryID = nil
            section = target
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                CachedAsyncImage(url: image)
                    .frame(height: 145)
                    .clipped()
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(title).font(.title2.weight(.semibold)).foregroundStyle(FilmilaColors.textPrimary)
                        Text(subtitle).font(.subheadline).foregroundStyle(FilmilaColors.textSecondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.forward").foregroundStyle(lavender)
                }
                .padding(16)
            }
            .background(FilmilaColors.surface)
            .clipShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filter(nil, tr("الكل", "All"))
                ForEach(vm.categories) { category in
                    filter(category.id, CommunityCategory.name(category.name, locale: locale))
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
        .padding(.horizontal, -20)
    }

    private func filter(_ id: Int?, _ title: String) -> some View {
        Button { categoryID = id } label: {
            Text(title)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .foregroundStyle(categoryID == id ? FilmilaColors.primaryActionForeground : FilmilaColors.textPrimary)
                .background(categoryID == id ? FilmilaColors.primaryActionFill : FilmilaColors.surfaceBright, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(categoryID == id ? .isSelected : [])
    }

    @ViewBuilder private func content(_ section: Section) -> some View {
        let posts = vm.posts.filter { post in
            section == .films ? post.isFilmClub : !post.isFilmClub && (categoryID == nil || post.categoryId == categoryID)
        }.sorted { a, b in
            let first = a.createdAt ?? .distantPast
            let second = b.createdAt ?? .distantPast
            return newestFirst ? first > second : first < second
        }
        if vm.isLoading && !vm.hasLoaded {
            ProgressView().frame(maxWidth: .infinity).padding(40)
        } else if vm.errorMessage != nil && !vm.hasLoaded {
            VStack(spacing: 12) {
                Text(tr("تعذر تحميل النقاشات. تحقق من الاتصال وحاول مجددًا.", "Could not load discussions. Check your connection and retry.")).font(.subheadline)
                Button(tr("إعادة المحاولة", "Retry")) { Task { await vm.load() } }
            }.frame(maxWidth: .infinity).padding(24)
        } else if posts.isEmpty {
            Text(tr("لا توجد منشورات بعد", "No posts yet"))
                .foregroundStyle(FilmilaColors.textSecondary)
                .frame(maxWidth: .infinity).padding(32)
        } else if section == .films {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: typeSize.isAccessibilitySize ? 1 : 2), alignment: .leading, spacing: 20) {
                ForEach(posts) { post in
                    VStack(alignment: .leading, spacing: 0) {
                        NavigationLink {
                            PostDetailView(postId: post.id, container: container)
                                .toolbar(.hidden, for: .tabBar)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                Color.clear.aspectRatio(2.0 / 3.0, contentMode: .fit)
                                    .overlay { CachedAsyncImage(url: post.imageUrl, contentMode: .fill) }
                                    .clipped()
                                    .background(FilmilaColors.surfaceElevated)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(FilmilaColors.cardBorder))
                                Text(post.title).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                                    .foregroundStyle(FilmilaColors.textPrimary)
                                    .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain)
                        HStack(spacing: 4) {
                            Group {
                                if let count = post.commentCount, count > 0 {
                                    Label("\(count)", systemImage: "bubble.right")
                                        .accessibilityLabel(Text("community_comments_heading"))
                                        .accessibilityValue(Text("\(count)"))
                                } else {
                                    Text(tr("شارك برأيك", "Join the discussion")).lineLimit(1)
                                }
                            }
                            .font(.subheadline)
                            .foregroundStyle(FilmilaColors.accent)
                            Spacer(minLength: 0)
                            safety(post)
                        }
                    }
                }
            }
        } else {
            LazyVStack(spacing: 16) {
                ForEach(posts) { post in
                    ZStack(alignment: .topTrailing) {
                        NavigationLink {
                            PostDetailView(postId: post.id, container: container)
                                .toolbar(.hidden, for: .tabBar)
                        } label: {
                            CommunityPostCard(post: post, badgeColor: lavender)
                        }.buttonStyle(.plain)
                        safety(post)
                    }
                }
            }
        }
    }

    private func safety(_ post: ForumPost) -> some View {
        ForumSafetyMenu(postId: post.id, commentId: nil, authorId: post.authorId) {
            Task { await vm.load(); await loadSocial() }
        }
        .background(FilmilaColors.surface, in: Circle())
        .padding(6)
    }
}


// MARK: - Native Filmila Social cinema discovery
// Reads exactly the same published movie tables as social.filmila.com.
// The independent Filmila watching and payment logic remain untouched.
private struct SocialCuratedMovie: Decodable, Identifiable {
    let id: UUID
    let title: String
    let title_en: String?
    let poster_key: String?
    let release_year: Int?
    let synopsis: String?
    let director: String?
    let genre: String?
    let discussion_prompt: String?
    let is_featured: Bool
}

private struct SocialAvailableFilm: Decodable, Identifiable {
    let id: Int
    let title: String
    let thumbnail_url: String?
    let filmmaker: String?
    let genre: String?
}

private func socialPosterURL(_ key: String?) -> String? { SocialProfileMedia.url(key) }

/// Filmila composer: compact at rest, expands to a multi-line editor above the keyboard.
// Return finishes editing without publishing; multiline pasted text and wrapping remain supported.
enum FilmilaComposerKeyboard {
    static func isReturn(_ previous: String, _ current: String) -> Bool {
        current == previous + "\n"
    }

    @MainActor
    static func dismiss(_ focus: FocusState<Bool>.Binding) {
        focus.wrappedValue = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

struct FilmilaReplyDock: View {
    @Binding var text: String
    var focus: FocusState<Bool>.Binding
    var placeholder: String
    var sendTitle: String
    var avatarURL: String?
    var canSend: Bool
    var sending: Bool
    var count: Int
    var limit: Int
    var readingPaper = false
    var resetRevision: Int
    var focusRequest: Int
    var onSend: () -> Void
    @Environment(\.locale) private var locale
    @State private var previousText = ""
    @State private var isEditing = false

    init(text: Binding<String>, focus: FocusState<Bool>.Binding, placeholder: String,
         sendTitle: String, avatarURL: String?, canSend: Bool, sending: Bool,
         count: Int, limit: Int, readingPaper: Bool = false, resetRevision: Int = 0,
         focusRequest: Int = 0, onSend: @escaping () -> Void) {
        self._text = text
        self.focus = focus
        self.placeholder = placeholder
        self.sendTitle = sendTitle
        self.avatarURL = avatarURL
        self.canSend = canSend
        self.sending = sending
        self.count = count
        self.limit = limit
        self.readingPaper = readingPaper
        self.resetRevision = resetRevision
        self.focusRequest = focusRequest
        self.onSend = onSend
    }

    private var arabic: Bool { locale.language.languageCode?.identifier == "ar" }

    private var expanded: Bool { isEditing || !text.isEmpty || sending }

    @MainActor
    private func endEditing() {
        if focus.wrappedValue { FilmilaComposerKeyboard.dismiss(focus) }
        isEditing = false
    }
    private var ink: Color { readingPaper ? FilmilaColors.readingInk : FilmilaColors.textPrimary }
    private var muted: Color { readingPaper ? FilmilaColors.readingMuted : FilmilaColors.textSecondary }
    private var border: Color { readingPaper ? FilmilaColors.readingBorder : FilmilaColors.cardBorder }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                if expanded {
                    CachedAsyncImage(url: avatarURL, placeholderSymbol: "person.crop.circle.fill")
                        .frame(width: 32, height: 32).clipShape(Circle())
                        .accessibilityHidden(true)
                }
                if isEditing {
                    TextField("", text: $text, prompt: Text(placeholder).foregroundColor(muted), axis: .vertical)
                        .font(.filmilaBody)
                        .foregroundStyle(ink)
                        .textFieldStyle(.plain)
                        .lineLimit(1...5)
                        .focused(focus)
                        .submitLabel(.done)
                        .onSubmit { endEditing() }
                        .onAppear { previousText = text }
                        .task {
                            // Focus only once the newly mounted editor can receive it.
                            await Task.yield()
                            guard isEditing, !Task.isCancelled else { return }
                            focus.wrappedValue = true
                        }
                        .onChange(of: text) { current in
                            let previous = previousText
                            previousText = current
                            if focus.wrappedValue && FilmilaComposerKeyboard.isReturn(previous, current) {
                                previousText = previous
                                text = previous
                                endEditing()
                            }
                        }
                        .accessibilityLabel(placeholder)
                        .frame(minHeight: 28)
                } else {
                    Button { isEditing = true } label: {
                        Text(text.isEmpty ? placeholder : text)
                            .font(.filmilaBody)
                            .foregroundStyle(text.isEmpty ? muted : ink)
                            .lineLimit(5)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(placeholder)

                }
            }
            if expanded {
                HStack(spacing: 8) {
                    Text("\(count)/\(limit)").font(.caption.monospacedDigit())
                        .foregroundStyle(count > limit ? FilmilaColors.destructive : muted)
                        .accessibilityLabel("\(count) / \(limit)")
                    Spacer(minLength: 0)
                    if isEditing {
                        Button {
                            endEditing()
                        } label: {
                            Image(systemName: "keyboard.chevron.compact.down")
                                .foregroundStyle(muted)
                                .frame(width: 44, height: 44)
                        }.buttonStyle(.plain)
                            .accessibilityLabel(arabic ? "إخفاء لوحة المفاتيح" : "Hide keyboard")
                    }
                    Button(action: onSend) {
                        HStack(spacing: 6) {
                            if sending { ProgressView().tint(.white) }
                            else { Image(systemName: "arrow.up.right").font(.caption.weight(.semibold)) }
                            Text(sendTitle).font(.filmilaCaptionMd)
                        }
                        .padding(.horizontal, 16).frame(minHeight: 44)
                        .foregroundStyle(.white)
                        .background((readingPaper ? FilmilaColors.readingInk : FilmilaColors.primaryActionFill)
                            .opacity(canSend ? 1 : 0.42), in: RoundedRectangle(cornerRadius: 14))
                    }.buttonStyle(.plain).disabled(!canSend)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(readingPaper ? Color.white : FilmilaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: expanded ? 18 : 24))
        .overlay(RoundedRectangle(cornerRadius: expanded ? 18 : 24)
            .strokeBorder(expanded && !readingPaper ? FilmilaColors.cinemaCyan.opacity(0.35) : border))
        .onChange(of: resetRevision) { _ in endEditing() }
        .onChange(of: focusRequest) { _ in isEditing = true }
        .onChange(of: focus.wrappedValue) { focused in
            if !focused { isEditing = false }
        }
        .onDisappear {
            isEditing = false
            focus.wrappedValue = false
        }
    }
}

private struct SocialPostImage: View {
    let url: String?
    @State private var image: UIImage?
    @State private var loadedURL: String?
    @State private var failed = false

    var body: some View {
        Group {
            if loadedURL == url, let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 420)
            } else {
                ZStack {
                    FilmilaColors.surface
                    if failed { Image(systemName: "photo").foregroundStyle(FilmilaColors.textMuted) }
                    else { ProgressView().tint(FilmilaColors.cinemaCyan) }
                }.frame(height: 124)
            }
        }
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .task(id: url) {
            image = nil; loadedURL = nil; failed = false
            guard let url, let remote = URL(string: url), remote.scheme == "https" else { failed = true; return }
            do {
                let result = try await FilmImageLoader.shared.image(url: remote, pixels: 1600)
                guard !Task.isCancelled else { return }
                image = result; loadedURL = url
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}

private struct SocialMoviePoster: View {
    let url: String?
    let title: String
    let subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            CachedAsyncImage(url: url, contentMode: .fit)
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .background(FilmilaColors.surface)
                .clipShape(RoundedRectangle(cornerRadius: 11))
            Text(title).font(.subheadline.weight(.semibold))
                .foregroundStyle(FilmilaColors.textPrimary).lineLimit(2)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle).font(.caption).foregroundStyle(FilmilaColors.textSecondary).lineLimit(1)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SocialCinemaLibraryView: View {
    let container: AppContainer
    @Environment(\.locale) private var locale
    @State private var movies: [SocialCuratedMovie] = []
    @State private var films: [SocialAvailableFilm] = []
    @State private var filter: Filter = .weekly
    @State private var query = ""
    @FocusState private var queryFocused: Bool
    @State private var genre = ""
    @State private var isLoading = false
    @State private var errorMessage: String?

    private enum Filter: String, CaseIterable, Identifiable {
        case weekly, available, all, genres
        var id: String { rawValue }
    }

    private var arabic: Bool { locale.language.languageCode?.identifier == "ar" }
    private func tr(_ ar: String, _ en: String) -> String { arabic ? ar : en }
    private func filterName(_ value: Filter) -> String {
        switch value {
        case .weekly: return tr("اختيارات الأسبوع", "Weekly picks")
        case .available: return tr("متاحة على فلميلا", "On Filmila")
        case .all: return tr("جميع الأفلام", "All films")
        case .genres: return tr("تصنيفات", "Genres")
        }
    }
    private var filteredMovies: [SocialCuratedMovie] {
        guard filter != .available else { return [] }
        return movies.filter { movie in
            let weeklyMatch = filter != .weekly || movie.is_featured || !query.isEmpty
            let genreMatch = genre.isEmpty || movie.genre == genre
            let searchMatch = query.isEmpty || [movie.title, movie.title_en ?? "", movie.director ?? "", movie.genre ?? ""]
                .contains { $0.localizedCaseInsensitiveContains(query) }
            return weeklyMatch && genreMatch && searchMatch
        }
    }
    private var filteredFilms: [SocialAvailableFilm] {
        guard filter != .weekly || !query.isEmpty else { return [] }
        return films.filter { film in
            (genre.isEmpty || film.genre == genre) && (query.isEmpty ||
                [film.title, film.filmmaker ?? "", film.genre ?? ""]
                    .contains { $0.localizedCaseInsensitiveContains(query) })
        }
    }
    private func genreLabel(_ value: String) -> String {
        let keys: [String: String] = ["drama": "genre_drama", "thriller": "genre_thriller",
            "documentary": "genre_documentary", "comedy": "genre_comedy", "horror": "genre_horror",
            "romance": "genre_romance", "animation": "genre_animation"]
        guard let key = keys[value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] else { return value }
        return AppLanguageController.shared.localized(key)
    }

    private var genres: [String] {
        Array(Set(movies.compactMap(\.genre) + films.compactMap(\.genre))).sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(FilmilaColors.textSecondary)
                TextField(tr("ابحث عن أي فيلم أو مخرج", "Search films and directors"), text: $query)
                    .focused($queryFocused)
                    .preference(key: RootTabKeyboardFocusKey.self, value: queryFocused)
                    .submitLabel(.search)
                    .onSubmit { queryFocused = false }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .padding(14)
            .background(FilmilaColors.surface, in: RoundedRectangle(cornerRadius: 13))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Filter.allCases) { item in
                        Button { filter = item; genre = ""; query = "" } label: {
                            Text(filterName(item)).font(.subheadline.weight(.medium))
                                .foregroundStyle(filter == item ? FilmilaColors.textPrimary : FilmilaColors.textSecondary)
                                .padding(.horizontal, 13).padding(.vertical, 10)
                                .background(filter == item ? FilmilaColors.accentSubtle : FilmilaColors.surface, in: Capsule())
                                .overlay(Capsule().stroke(filter == item ? FilmilaColors.accent : FilmilaColors.cardBorder))
                        }.buttonStyle(.plain)
                    }
                }
            }
            if filter == .genres {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(genres, id: \.self) { item in
                            Button { genre = genre == item ? "" : item } label: {
                                Text(genreLabel(item)).font(.caption)
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .background(genre == item ? FilmilaColors.accentSubtle : FilmilaColors.surface, in: Capsule())
                                    .foregroundStyle(genre == item ? FilmilaColors.accent : FilmilaColors.textPrimary)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            if isLoading { ProgressView().frame(maxWidth: .infinity).padding(24) }
            if let errorMessage {
                Text(errorMessage).font(.subheadline).foregroundStyle(FilmilaColors.textSecondary)
                Button(tr("إعادة المحاولة", "Retry")) { Task { await load() } }
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 13), GridItem(.flexible(), spacing: 13)], spacing: 21) {
                ForEach(filteredMovies) { movie in
                    NavigationLink {
                        SocialCuratedMovieDetailView(movie: movie)
                    } label: {
                        SocialMoviePoster(url: socialPosterURL(movie.poster_key), title: movie.title,
                                          subtitle: movie.release_year.map(String.init))
                    }.buttonStyle(.plain)
                }
                ForEach(filteredFilms) { film in
                    NavigationLink {
                        FilmDetailView(filmId: film.id, container: container)
                    } label: {
                        SocialMoviePoster(url: film.thumbnail_url, title: film.title, subtitle: film.genre.map(genreLabel))
                    }.buttonStyle(.plain)
                    .contextMenu {
                        NavigationLink {
                            FilmDetailView(filmId: film.id, container: container)
                        } label: { Label(tr("صفحة الفيلم والمكتبة", "Film page & library"), systemImage: "bookmark") }
                    }
                }
            }
            if !isLoading && errorMessage == nil && filteredMovies.isEmpty && filteredFilms.isEmpty {
                Text(tr("لا توجد أفلام في هذا الاختيار حاليًا", "No films in this selection yet"))
                    .font(.subheadline).foregroundStyle(FilmilaColors.textSecondary)
                    .frame(maxWidth: .infinity).padding(28)
            }
        }
        .task { await load() }
    }

    @MainActor private func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            movies = try await SupabaseManager.shared.client.from("social_movies")
                .select("id,title,title_en,poster_key,release_year,synopsis,director,genre,discussion_prompt,is_featured")
                .eq("is_published", value: true).order("created_at", ascending: false).execute().value
            errorMessage = nil
        } catch {
            errorMessage = tr("تعذر تحميل مكتبة سوشل", "Could not load Social's film library")
        }
        do {
            films = try await SupabaseManager.shared.client.from("film_catalog")
                .select("id,title,thumbnail_url,filmmaker,genre")
                .eq("status", value: "approved").order("upload_date", ascending: false).execute().value
        } catch {
            // Curated Social movies stay available even if Filmila's catalog read fails.
        }
    }
}

private struct SocialCuratedMovieDetailView: View {
    let movie: SocialCuratedMovie
    @EnvironmentObject private var auth: AuthService
    @Environment(\.locale) private var locale
    @State private var reactions: [MovieReaction] = []
    @State private var posts: [MoviePost] = []
    @State private var authors: [UUID: SocialPublicCommentAuthor] = [:]
    @State private var impressionLoadGeneration = 0
    @State private var draft = ""
    @FocusState private var impressionFocused: Bool
    @State private var impressionEditorRevision = 0
    @State private var sendingImpression = false
    @State private var busy = false
    @State private var message: String?

    private struct MovieReaction: Decodable {
        let user_id: UUID
        let reaction: String
    }
    private struct MoviePost: Decodable, Identifiable {
        let id: UUID
        let user_id: UUID
        let content: String
        let created_at: String?
    }
    private struct ReactionChoice: Identifiable {
        let id: String
        let emoji: String
        let title: String
    }
    private var choices: [ReactionChoice] {
        [ReactionChoice(id: "cried", emoji: "😢", title: "أبكاني"),
         ReactionChoice(id: "laughed", emoji: "😂", title: "أضحكني"),
         ReactionChoice(id: "shocked", emoji: "😳", title: "صدمني"),
         ReactionChoice(id: "thought", emoji: "🤔", title: "فكّرني"),
         ReactionChoice(id: "confused", emoji: "🌀", title: "ما فهمته")]
    }
    private var arabic: Bool { locale.language.languageCode?.identifier == "ar" }
    private func tr(_ ar: String, _ en: String) -> String { arabic ? ar : en }
    private var ownReaction: String? {
        guard let user = auth.session?.user.id else { return nil }
        return reactions.first { $0.user_id == user }?.reaction
    }
    private func reactionCount(_ code: String) -> Int { reactions.filter { $0.reaction == code }.count }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .top, spacing: 16) {
                    CachedAsyncImage(url: socialPosterURL(movie.poster_key), contentMode: .fit)
                        .frame(width: 112, height: 168).background(FilmilaColors.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 9) {
                        Text(movie.title).font(.title2.bold())
                        if let title = movie.title_en { Text(title).font(.subheadline).foregroundStyle(FilmilaColors.textSecondary) }
                        if let year = movie.release_year { Text(String(year)).font(.caption).foregroundStyle(FilmilaColors.textSecondary) }
                        if let director = movie.director { Text(director).font(.subheadline) }
                    }
                }
                NativeCinemaFilmActions(movieID: movie.id)
                if let synopsis = movie.synopsis, !synopsis.isEmpty {
                    Text(synopsis).font(.body).foregroundStyle(FilmilaColors.textSecondary).lineSpacing(5)
                }
                if let prompt = movie.discussion_prompt, !prompt.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(tr("موضوع النقاش", "Discussion prompt"))
                            .font(.caption.weight(.semibold)).foregroundStyle(FilmilaColors.accent)
                        Text(prompt).font(.headline)
                    }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        .background(FilmilaColors.surface, in: RoundedRectangle(cornerRadius: 13))
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text(tr("كيف كان أثر الفيلم عليك؟", "How did the film make you feel?"))
                        .font(.headline)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(choices) { item in
                                Button { Task { await react(item.id) } } label: {
                                    VStack(spacing: 6) {
                                        Text(item.emoji).font(.title3)
                                        Text(item.title).font(.caption)
                                        let count = reactionCount(item.id)
                                        if count > 0 { Text(String(count)).font(.caption2) }
                                    }
                                    .foregroundStyle(FilmilaColors.textPrimary)
                                    .padding(.horizontal, 11).padding(.vertical, 9)
                                    .background(ownReaction == item.id ? FilmilaColors.accentSubtle : FilmilaColors.surface, in: RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(ownReaction == item.id ? FilmilaColors.accent : FilmilaColors.cardBorder))
                                }.buttonStyle(.plain).disabled(busy || auth.session == nil)
                            }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text(tr("شارك انطباعك", "Share your impression")).font(.headline)
                    if auth.session == nil {
                        Text(tr("سجل الدخول من حسابك للمشاركة", "Sign in to share your thoughts"))
                            .font(.subheadline).foregroundStyle(FilmilaColors.textSecondary)
                    } else {
                        FilmilaReplyDock(text: $draft, focus: $impressionFocused,
                            placeholder: tr("ما انطباعك عن الفيلم؟", "What did you think of the film?"),
                            sendTitle: tr("نشر", "Post"), avatarURL: auth.displayAvatarURL,
                            canSend: !busy && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && draft.count <= 1000,
                            sending: sendingImpression, count: draft.count, limit: 1000, resetRevision: impressionEditorRevision) {
                            Task { await postImpression() }
                        }
                    }
                }
                if let message { Text(message).font(.subheadline).foregroundStyle(FilmilaColors.textSecondary) }
                Text(tr("حديث المجتمع", "Community discussion")).font(.headline)
                if posts.isEmpty {
                    Text(tr("كن أول من يشارك انطباعه", "Be the first to share an impression"))
                        .font(.subheadline).foregroundStyle(FilmilaColors.textSecondary)
                }
                ForEach(posts) { post in
                    let author = authors[post.user_id]
                    let isOwn = post.user_id == auth.session?.user.id
                    let own = isOwn && auth.profile?.id == post.user_id ? auth.profile : nil
                    CommentAuthorCard(
                        displayName: CommentIdentity.displayName([author?.display_name, own?.resolvedDisplayName]),
                        username: author?.username,
                        avatarURL: isOwn ? auth.displayAvatarURL : socialPosterURL(author?.avatar_url),
                        createdAt: post.created_at.flatMap { socialCommentDate($0) },
                        content: post.content,
                        isOwn: isOwn
                    ) { EmptyView() }
                }
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(FilmilaColors.background.ignoresSafeArea())
        .navigationTitle(movie.title).navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .onChange(of: auth.session?.user.id) { _ in
            impressionLoadGeneration += 1
            posts = []; reactions = []; authors = [:]; draft = ""
            impressionFocused = false
        }
        .task(id: auth.session?.user.id) { await load() }
    }

    @MainActor private func load() async {
        impressionLoadGeneration += 1
        let generation = impressionLoadGeneration
        let viewer = auth.session?.user.id
        do {
            let client = SupabaseManager.shared.client
            let loadedReactions: [MovieReaction] = try await client.from("social_movie_reactions")
                .select("user_id,reaction").eq("movie_id", value: movie.id.uuidString).execute().value
            let loadedPosts: [MoviePost] = try await client.from("social_posts")
                .select("id,user_id,content,created_at").eq("movie_id", value: movie.id.uuidString)
                .order("created_at", ascending: false).limit(50).execute().value
            let blocked = try await ForumSafetyService.shared.hiddenAuthors()
            let visible = loadedPosts.filter { !blocked.contains($0.user_id) }
            let identities = await fetchSocialCommentAuthors(Set(visible.map(\.user_id)))
            guard generation == impressionLoadGeneration, viewer == auth.session?.user.id, !Task.isCancelled else { return }
            reactions = loadedReactions
            posts = visible
            authors = identities
            message = nil
        } catch {
            guard generation == impressionLoadGeneration, viewer == auth.session?.user.id, !Task.isCancelled else { return }
            message = tr("تعذر تحميل الانطباعات والتفاعلات", "Could not load reactions or impressions")
        }
    }

    @MainActor private func react(_ code: String) async {
        guard let uid = auth.session?.user.id, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let client = SupabaseManager.shared.client
            if ownReaction == code {
                try await client.from("social_movie_reactions").delete()
                    .eq("user_id", value: uid.uuidString).eq("movie_id", value: movie.id.uuidString).execute()
            } else if ownReaction != nil {
                struct Change: Encodable { let reaction: String }
                try await client.from("social_movie_reactions").update(Change(reaction: code))
                    .eq("user_id", value: uid.uuidString).eq("movie_id", value: movie.id.uuidString).execute()
            } else {
                struct NewReaction: Encodable { let user_id: UUID; let movie_id: UUID; let reaction: String }
                try await client.from("social_movie_reactions")
                    .insert(NewReaction(user_id: uid, movie_id: movie.id, reaction: code)).execute()
            }
            await load()
        } catch { message = tr("تعذر حفظ التفاعل، تأكد من إنشاء حساب سوشل", "Could not save reaction. Check your Social profile") }
    }

    @MainActor private func postImpression() async {
        guard let uid = auth.session?.user.id, !busy else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 1000 else { return }
        busy = true
        sendingImpression = true
        defer { busy = false; sendingImpression = false }
        do {
            struct NewImpression: Encodable { let user_id: UUID; let movie_id: UUID; let content: String }
            let client = SupabaseManager.shared.client
            try CommentWriteIdentity.require(expected: uid, actual: client.auth.currentSession?.user.id)
            try await client.from("social_posts")
                .insert(NewImpression(user_id: uid, movie_id: movie.id, content: text)).execute()
            guard uid == auth.session?.user.id else { return }
            if draft.trimmingCharacters(in: .whitespacesAndNewlines) == text {
                draft = ""
                impressionEditorRevision += 1
            }
            sendingImpression = false
            await load()
        } catch {
            guard uid == auth.session?.user.id else { return }
            message = tr("تعذر نشر الانطباع، تأكد من إنشاء حساب سوشل", "Could not post impression. Check your Social profile")
        }
    }
}

private func socialCommentDate(_ raw: String) -> Date? {
    ISO8601DateFormatter().date(from: raw) ?? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: raw)
    }()
}

private struct NativeSocialBlock: Decodable { let blocked_id: UUID }

private struct NativeSocialEngagement: View {
    let postID: UUID
    let blocked: Set<UUID>
    var showReplies = false
    var onOpen: (() -> Void)? = nil
    var detailHeader: AnyView? = nil
    var shareText: String? = nil
    var replyName: ((UUID) -> String?)? = nil
    var replyAvatar: ((UUID) -> String?)? = nil
    var onReplyProfile: ((UUID) -> Void)? = nil
    var feedState: FeedEngagementState = .fallback
    var onSnapshot: ((SocialEngagementBatch.Snapshot, UUID?) -> Void)? = nil
    @FocusState private var replyFocused: Bool
    @EnvironmentObject private var auth: AuthService
    @Environment(\.locale) private var locale
    @State private var likesReady = false
    @State private var loadGeneration = 0
    @State private var likes: [Like] = []
    @State private var replies: [Reply] = []
    @State private var replyAuthors: [UUID: SocialPublicCommentAuthor] = [:]
    @State private var replyUsers: [UUID] = []
    @State private var repliesReady = false
    @State private var expanded = false
    @State private var draft = ""
    @State private var busy = false
    @State private var sendingReply = false
    @State private var replySentRevision = 0
    @State private var replyEditorRevision = 0
    @State private var replyFocusRequest = 0
    @State private var error: String?
    private struct Like: Codable { let user_id: UUID }
    private struct Reply: Decodable, Identifiable { let id: UUID; let user_id: UUID; let content: String; let created_at: String? }
    private struct ReplySummary: Decodable { let id: UUID; let user_id: UUID }
    private struct NewLike: Encodable { let post_id: UUID; let user_id: UUID }
    private struct NewReply: Encodable { let post_id: UUID; let user_id: UUID; let content: String }
    private var client: SupabaseClient { SupabaseManager.shared.client }
    private var visibleReplies: [Reply] { replies.filter { !blocked.contains($0.user_id) } }
    private func profileAction(for id: UUID) -> (() -> Void)? {
        guard replyAuthors[id] != nil, let onReplyProfile else { return nil }
        return { onReplyProfile(id) }
    }
    private var visibleReplyCount: Int { replyUsers.filter { !blocked.contains($0) }.count }
    private var needsFullReplies: Bool { detailHeader != nil || showReplies || expanded }
    private var liked: Bool { likes.contains { $0.user_id == auth.session?.user.id } }
    private func tr(_ ar: String, _ en: String) -> String { locale.language.languageCode?.identifier == "ar" ? ar : en }
    var body: some View {
        Group {
            if let detailHeader {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            detailHeader
                            actions
                            Divider()
                            Text(tr("الردود والنقاش", "Replies and discussion")).font(.headline)
                            replyList
                            Color.clear.frame(height: 1).id("social-replies-end")
                            if auth.session == nil { errorView }
                        }.padding(16)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if auth.session != nil { composer }
                    }
                    .task(id: replySentRevision) {
                        guard replySentRevision > 0 else { return }
                        // Wait for the keyboard inset, not for network activity.
                        do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
                        guard !replyFocused, !Task.isCancelled else { return }
                        proxy.scrollTo("social-replies-end", anchor: .bottom)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    actions
                    if expanded || showReplies {
                        replyList
                        if auth.session != nil { composer }
                    }
                    if !(expanded || showReplies) || auth.session == nil { errorView }
                }
            }
        }
        .onChange(of: auth.session?.user.id) { _ in
            loadGeneration += 1
            draft = ""
            replyFocused = false
            replies = []
            replyAuthors = [:]
            likes = []
            replyUsers = []
            likesReady = false
            repliesReady = false
            error = nil
        }
        .task(id: EngagementTaskKey(postID: postID, viewer: auth.session?.user.id,
                                    full: needsFullReplies, feedState: feedState)) {
            await synchronizeEngagement()
        }
    }

    private struct EngagementTaskKey: Equatable {
        let postID: UUID
        let viewer: UUID?
        let full: Bool
        let feedState: FeedEngagementState
    }

    @MainActor private func synchronizeEngagement() async {
        if needsFullReplies {
            await load()
            return
        }
        switch feedState {
        case .pending:
            likesReady = false
            error = nil
        case .ready(let snapshot):
            loadGeneration += 1
            likes = snapshot.likeUsers.map { Like(user_id: $0) }
            replyUsers = snapshot.replyUsers
            likesReady = true
            error = nil
        case .fallback:
            await load()
        }
    }

    @MainActor private func publishSnapshot(viewer: UUID?) {
        guard viewer == auth.session?.user.id else { return }
        onSnapshot?(SocialEngagementBatch.Snapshot(likeUsers: likes.map(\.user_id), replyUsers: replyUsers), viewer)
    }

    private var actions: some View {
        HStack(spacing: 24) {
            Button { Task { await toggleLike() } } label: {
                HStack { Image(systemName: liked ? "heart.fill" : "heart"); if !likes.isEmpty { Text(String(likes.count)) } }
            }.foregroundStyle(liked ? FilmilaColors.accent : FilmilaColors.textSecondary)
                .disabled(busy || !likesReady || auth.session == nil)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel(tr("إعجاب", "Like"))
                .accessibilityValue(Text(String(likes.count)))
            Button {
                if detailHeader != nil {
                    if auth.session != nil { replyFocusRequest += 1 }
                } else if let onOpen { onOpen() }
                else { expanded.toggle() }
            } label: {
                HStack { Image(systemName: "bubble"); if visibleReplyCount > 0 { Text(String(visibleReplyCount)) } }
            }.frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel(tr("الردود", "Replies"))
                .accessibilityValue(Text(String(visibleReplyCount)))
            Spacer()
            if let shareText {
                ShareLink(item: shareText) {
                    Image(systemName: "square.and.arrow.up").foregroundStyle(FilmilaColors.textSecondary)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel(tr("مشاركة", "Share"))
            }
        }.buttonStyle(.plain)
    }

    private var replyList: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !repliesReady && replies.isEmpty && error == nil {
                ProgressView().frame(maxWidth: .infinity)
            } else if repliesReady && visibleReplies.isEmpty && detailHeader != nil {
                Text(tr("كن أول من يشارك برأيه", "Be the first to reply")).font(.subheadline).foregroundStyle(FilmilaColors.textSecondary)
            }
            ForEach(visibleReplies) { reply in
                let author = replyAuthors[reply.user_id]
                let isOwn = reply.user_id == auth.session?.user.id
                let own = isOwn && auth.profile?.id == reply.user_id ? auth.profile : nil
                CommentAuthorCard(
                    displayName: CommentIdentity.displayName([author?.display_name, replyName?(reply.user_id), own?.resolvedDisplayName]),
                    username: author?.username,
                    avatarURL: isOwn ? auth.displayAvatarURL : (socialPosterURL(author?.avatar_url) ?? replyAvatar?(reply.user_id)),
                    createdAt: reply.created_at.flatMap { socialCommentDate($0) },
                    content: reply.content,
                    isOwn: isOwn,
                    onProfile: profileAction(for: reply.user_id)
                ) { EmptyView() }
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            errorView
            FilmilaReplyDock(text: $draft, focus: $replyFocused,
                placeholder: tr("اكتب ردك…", "Write a reply…"),
                sendTitle: tr("رد", "Reply"), avatarURL: auth.displayAvatarURL,
                canSend: canSend, sending: sendingReply, count: draft.count, limit: 1000,
                resetRevision: replyEditorRevision, focusRequest: replyFocusRequest) {
                Task { await send() }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(FilmilaColors.background)
    }

    private var canSend: Bool {
        auth.session != nil && !busy && repliesReady && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && draft.count <= 1000
    }

    @ViewBuilder private var errorView: some View {
        if let error {
            Text(error).font(.caption).foregroundStyle(FilmilaColors.destructive)
            Button(String(localized: "home_retry")) { Task { if !busy { await load() } } }.disabled(busy).frame(minHeight: 44)
        }
    }
    @MainActor private func load() async {
        loadGeneration += 1
        let request = loadGeneration
        let viewer = auth.session?.user.id
        likesReady = false
        let full = needsFullReplies
        if full { repliesReady = false }
        do {
            async let loadedLikes: [Like] = client.from("social_post_likes").select("user_id").eq("post_id", value: postID.uuidString).execute().value
            if full {
                let loaded: [Reply] = try await client.from("social_post_replies").select("id,user_id,content,created_at")
                    .eq("post_id", value: postID.uuidString).order("created_at", ascending: true).order("id", ascending: true).limit(100).execute().value
                guard request == loadGeneration, viewer == auth.session?.user.id, !Task.isCancelled else { return }
                let visible = loaded.filter { !blocked.contains($0.user_id) }
                let identities = await fetchSocialCommentAuthors(Set(visible.map(\.user_id)))
                guard request == loadGeneration, viewer == auth.session?.user.id, !Task.isCancelled else { return }
                replies = loaded
                replyAuthors = identities
                replyUsers = loaded.map(\.user_id)
                repliesReady = true
            } else {
                let loaded: [ReplySummary] = try await client.from("social_post_replies").select("id,user_id")
                    .eq("post_id", value: postID.uuidString).order("created_at", ascending: true).order("id", ascending: true).limit(100).execute().value
                guard request == loadGeneration, viewer == auth.session?.user.id, !Task.isCancelled else { return }
                replyUsers = loaded.map(\.user_id)
            }
            let newLikes = try await loadedLikes
            guard request == loadGeneration, !Task.isCancelled else { return }
            guard viewer == auth.session?.user.id else { return }
            likes = newLikes
            likesReady = true
            error = nil
            publishSnapshot(viewer: viewer)
        } catch {
            guard request == loadGeneration, !Task.isCancelled else { return }
            self.error = tr("تعذر تحميل التفاعلات", "Could not load interactions")
        }
    }
    @MainActor private func toggleLike() async {
        guard let uid = auth.session?.user.id, !busy, likesReady else { return }
        busy = true; defer { busy = false }
        do {
            let removing = liked
            if removing { try await client.from("social_post_likes").delete().eq("post_id", value: postID.uuidString).eq("user_id", value: uid.uuidString).execute() }
            else { try await client.from("social_post_likes").insert(NewLike(post_id: postID, user_id: uid)).execute() }
            guard uid == auth.session?.user.id else { return }
            if removing { likes.removeAll { $0.user_id == uid } }
            else if !likes.contains(where: { $0.user_id == uid }) { likes.append(Like(user_id: uid)) }
            self.error = nil
            publishSnapshot(viewer: uid)
        } catch { self.error = tr("تعذر حفظ الإعجاب", "Could not save like") }
    }
    @MainActor private func send() async {
        guard let uid = auth.session?.user.id, !busy else { return }
        let content = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty, content.count <= 1000 else { return }
        busy = true
        sendingReply = true
        defer { busy = false; sendingReply = false }
        do {
            loadGeneration += 1
            likesReady = false
            try CommentWriteIdentity.require(expected: uid, actual: client.auth.currentSession?.user.id)
            try await client.from("social_post_replies").insert(NewReply(post_id: postID, user_id: uid, content: content)).execute()
            guard uid == auth.session?.user.id else { return }
            if draft.trimmingCharacters(in: .whitespacesAndNewlines) == content {
                draft = ""
                replyEditorRevision += 1
            }
            sendingReply = false
            await load()
            if uid == auth.session?.user.id, repliesReady { replySentRevision += 1 }
            if uid == auth.session?.user.id, error != nil {
                self.error = tr("تم إرسال الرد، لكن تعذر تحديث القائمة. أعد تحميل الردود.", "Reply sent, but the list could not refresh. Reload replies.")
            }
        } catch {
            guard uid == auth.session?.user.id else { return }
            await load()
            guard uid == auth.session?.user.id else { return }
            self.error = tr("تعذر تأكيد إرسال الرد. تحقق من الردود قبل المحاولة مجددًا.", "Could not confirm the reply. Check replies before trying again.")
        }
    }
}

private struct NativeCinemaEntry: Codable, Identifiable {
    let id: UUID
    let movie_id: UUID?
    let film_id: Int?
    var favorite: Bool
    var watchlist: Bool
    var watched: Bool
    var rating: Int?
}

private struct NativeCinemaFilmActions: View {
    let movieID: UUID
    @EnvironmentObject private var auth: AuthService
    @Environment(\.locale) private var locale
    @State private var entry: NativeCinemaEntry?
    @State private var busy = false
    @State private var ready = false
    @State private var loadedViewer: UUID?
    @State private var error: String?
    private func tr(_ ar: String, _ en: String) -> String { locale.language.languageCode?.identifier == "ar" ? ar : en }
    var body: some View {
        if auth.session != nil {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Button { Task { await save("favorite") } } label: { Label(tr("المفضلة", "Favorite"), systemImage: entry?.favorite == true ? "heart.fill" : "heart") }
                    Spacer()
                    Button { Task { await save("watchlist") } } label: { Label(tr("أشاهد لاحقًا", "Watchlist"), systemImage: entry?.watchlist == true ? "bookmark.fill" : "bookmark") }
                }.font(.subheadline)
                Button { Task { await save("watched") } } label: { Label(tr("شاهدته", "Watched"), systemImage: entry?.watched == true ? "checkmark.circle.fill" : "checkmark.circle") }
                HStack {
                    ForEach(1...5, id: \.self) { star in
                        Button { Task { await save("rating", rating: star) } } label: {
                            Image(systemName: (entry?.rating ?? 0) >= star ? "star.fill" : "star").foregroundStyle(Color.yellow)
                        }.accessibilityLabel(String(star))
                    }
                    if entry?.rating != nil { Button(tr("مسح", "Clear")) { Task { await save("rating") } }.font(.caption) }
                }
                if let error { Text(error).font(.caption).foregroundStyle(.secondary) }
            }.buttonStyle(.plain).disabled(busy || !ready || loadedViewer != auth.session?.user.id).padding(12)
                .background(FilmilaColors.surface, in: RoundedRectangle(cornerRadius: 12))
                .task(id: auth.session?.user.id) { await load() }
            if !ready, error != nil {
                Button(tr("إعادة المحاولة", "Retry")) { Task { await load() } }
                    .disabled(busy)
            }
        }
    }
    @MainActor private func load() async {
        ready = false; entry = nil; loadedViewer = nil; error = nil
        guard let uid = auth.session?.user.id else { return }
        do {
            let client = SupabaseManager.shared.client
            try CommentWriteIdentity.require(expected: uid, actual: try await client.auth.session.user.id)
            let rows: [NativeCinemaEntry] = try await client.from("social_cinema_library")
                .select("id,movie_id,film_id,favorite,watchlist,watched,rating")
                .eq("user_id", value: uid.uuidString).eq("movie_id", value: movieID.uuidString).execute().value
            guard !Task.isCancelled, uid == auth.session?.user.id else { return }
            entry = rows.first; loadedViewer = uid; ready = true
        } catch {
            guard !Task.isCancelled, uid == auth.session?.user.id else { return }
            self.error = tr("تعذر تحميل مكتبتك السينمائية", "Could not load your cinema library")
        }
    }
    @MainActor private func save(_ field: String, rating: Int? = nil) async {
        guard let uid = auth.session?.user.id, loadedViewer == uid, ready, !busy else { return }
        busy = true; defer { busy = false }
        var next = entry ?? NativeCinemaEntry(id: UUID(), movie_id: movieID, film_id: nil, favorite: false, watchlist: false, watched: false, rating: nil)
        switch field {
        case "favorite": next.favorite.toggle()
        case "watchlist": next.watchlist.toggle()
        case "watched": next.watched.toggle()
        default: next.rating = rating
        }
        struct Payload: Encodable {
            let id: UUID; let user_id: UUID; let movie_id: UUID?; let film_id: Int?
            let favorite: Bool; let watchlist: Bool; let watched: Bool; let rating: Int?
            enum CodingKeys: String, CodingKey { case id,user_id,movie_id,film_id,favorite,watchlist,watched,rating }
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(id, forKey: .id); try c.encode(user_id, forKey: .user_id)
                try c.encode(movie_id, forKey: .movie_id); try c.encode(film_id, forKey: .film_id)
                try c.encode(favorite, forKey: .favorite); try c.encode(watchlist, forKey: .watchlist)
                try c.encode(watched, forKey: .watched); try c.encode(rating, forKey: .rating)
            }
        }
        do {
            let client = SupabaseManager.shared.client
            try CommentWriteIdentity.require(expected: uid, actual: try await client.auth.session.user.id)
            guard uid == auth.session?.user.id else { return }
            try await client.from("social_cinema_library").upsert(Payload(id: next.id, user_id: uid, movie_id: movieID, film_id: nil, favorite: next.favorite, watchlist: next.watchlist, watched: next.watched, rating: next.rating)).execute()
            guard uid == auth.session?.user.id else { return }
            await load()
        } catch {
            guard uid == auth.session?.user.id else { return }
            self.error = tr("تعذر حفظ الاختيار", "Could not save selection")
        }
    }
}

/// Shared public profile identity; no invented banner or follower statistics.
private struct CinemaProfileHeader: View {
    let name: String
    let username: String
    let avatarKey: String?
    let coverKey: String?
    var bio: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            GeometryReader { geo in
                ZStack {
                    if let url = socialPosterURL(coverKey) {
                        CachedAsyncImage(url: url, placeholderSymbol: "photo")
                    } else {
                        LinearGradient(colors: [FilmilaColors.surfaceBright, FilmilaColors.cinemaBlue.opacity(0.26),
                                                FilmilaColors.accent.opacity(0.22), FilmilaColors.background],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                        Image(systemName: "film.stack").font(.system(size: 40, weight: .ultraLight))
                            .foregroundStyle(FilmilaColors.textSecondary.opacity(0.4))
                    }
                }.frame(width: geo.size.width, height: geo.size.height).clipped()
            }
            .aspectRatio(8.0 / 3.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(FilmilaColors.cardBorder))
            HStack(alignment: .bottom, spacing: 12) {
                Group {
                    if let url = socialPosterURL(avatarKey) {
                        CachedAsyncImage(url: url, placeholderSymbol: "person.crop.circle.fill")
                    } else {
                        Circle().fill(FilmilaColors.surfaceElevated)
                            .overlay {
                                Text(String(name.prefix(1))).font(.system(size: 31, weight: .semibold))
                                    .foregroundStyle(FilmilaColors.cinemaCyan)
                            }
                    }
                }.frame(width: 76, height: 76).clipShape(Circle())
                    .overlay(Circle().strokeBorder(FilmilaColors.background, lineWidth: 4))
                    .padding(.top, -30)
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).font(.filmilaTitle).foregroundStyle(FilmilaColors.textPrimary)
                    Text("@" + username).font(.filmilaCaption).foregroundStyle(FilmilaColors.textSecondary)
                        .environment(\.layoutDirection, .leftToRight)
                }.padding(.bottom, 3)
                Spacer(minLength: 0)
            }.padding(.horizontal, 10)
            if let bio, !bio.isEmpty {
                Text(bio).font(.filmilaBody).foregroundStyle(FilmilaColors.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
            }
        }
    }
}

private struct SocialProfileImageEditor: View {
    let kind: SocialProfileMedia.Kind
    let viewer: UUID
    let previousKey: String?
    let onSaved: (String?) -> Void
    @EnvironmentObject private var auth: AuthService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var selection: PhotosPickerItem?
    @State private var prepared: Data?
    @State private var preview: UIImage?
    @State private var preparedItem: PhotosPickerItem?
    @State private var uploadedKey: String?
    @State private var preparing = false
    @State private var saving = false
    @State private var confirmRemoval = false
    @State private var error: String?
    private var arabic: Bool { locale.language.languageCode?.identifier == "ar" }
    private func tr(_ ar: String, _ en: String) -> String { arabic ? ar : en }
    private var title: String { kind == .avatar ? tr("الصورة الشخصية", "Profile photo") : tr("صورة الغلاف", "Cover photo") }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    GeometryReader { geo in
                        Group {
                            if let preview {
                                Image(uiImage: preview).resizable().scaledToFill()
                            } else if let previousKey {
                                CachedAsyncImage(url: socialPosterURL(previousKey), placeholderSymbol: kind == .avatar ? "person.crop.circle.fill" : "photo")
                            } else {
                                FilmilaColors.surfaceElevated.overlay {
                                    Image(systemName: kind == .avatar ? "person.crop.circle.fill" : "photo")
                                        .font(.system(size: 44)).foregroundStyle(FilmilaColors.textMuted)
                                }
                            }
                        }.frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                    }
                    .aspectRatio(kind == .avatar ? 1 : 8.0 / 3.0, contentMode: .fit)
                    .frame(maxWidth: kind == .avatar ? 152 : .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: kind == .avatar ? 76 : 14))
                    .frame(maxWidth: .infinity)
                    Text(kind == .avatar ? tr("تُقص الصورة من المنتصف بشكل دائري.", "Your photo is center-cropped into a circle.") : tr("يفضل اختيار صورة أفقية بنسبة ٨:٣.", "A horizontal 8:3 image works best."))
                        .font(.filmilaCaption).foregroundStyle(FilmilaColors.textSecondary)
                    PhotosPicker(selection: $selection, matching: .images) {
                        Label(tr("اختيار صورة", "Choose photo"), systemImage: "photo.on.rectangle")
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }.buttonStyle(.bordered).tint(FilmilaColors.cinemaCyan).disabled(saving)
                    if preparing { ProgressView(tr("جارٍ تجهيز الصورة", "Preparing photo")) }
                    if let error { Text(error).font(.filmilaCaption).foregroundStyle(FilmilaColors.destructive) }
                    Button { Task { await save(remove: false) } } label: {
                        HStack {
                            if saving { ProgressView().tint(.white) }
                            Text(tr("حفظ الصورة", "Save photo"))
                        }
                    }.buttonStyle(FilmilaPrimaryButtonStyle())
                        .disabled(saving || preparing || prepared == nil || selection != preparedItem)
                    if previousKey != nil {
                        Button(tr("إزالة الصورة الحالية", "Remove current photo"), role: .destructive) { confirmRemoval = true }
                            .frame(minHeight: 44).disabled(saving || preparing)
                    }
                }.padding(20)
            }.background(FilmilaColors.background)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("إلغاء", "Cancel")) { dismiss() }.disabled(saving)
                }
            }
            .confirmationDialog(tr("إزالة الصورة الحالية؟", "Remove current photo?"), isPresented: $confirmRemoval, titleVisibility: .visible) {
                Button(tr("إزالة", "Remove"), role: .destructive) { Task { await save(remove: true) } }
                Button(tr("إلغاء", "Cancel"), role: .cancel) {}
            }
        }
        .interactiveDismissDisabled(saving)
        .task(id: selection) { await prepare(selection) }
        .onChange(of: auth.session?.user.id) { _ in dismiss() }
    }

    @MainActor private func prepare(_ item: PhotosPickerItem?) async {
        guard item == selection, !Task.isCancelled, !saving else { return }
        prepared = nil; preview = nil; preparedItem = nil; uploadedKey = nil; error = nil
        guard let item else { preparing = false; return }
        preparing = true
        defer { if selection == item { preparing = false } }
        do {
            guard let original = try await item.loadTransferable(type: Data.self) else { throw URLError(.cannotDecodeContentData) }
            let maxPixels = kind == .avatar ? 1024 : 1600
            let result = await Task.detached(priority: .userInitiated) {
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixels
                ]
                guard let source = CGImageSourceCreateWithData(original as CFData, nil),
                      let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil as Data? }
                let image = UIImage(cgImage: thumbnail)
                for quality in [0.85, 0.7, 0.55] as [CGFloat] {
                    if let data = image.jpegData(compressionQuality: quality), data.count <= 3_500_000 { return data }
                }
                return nil
            }.value
            guard !Task.isCancelled, selection == item, viewer == auth.session?.user.id else { return }
            guard let result, let image = UIImage(data: result) else { throw URLError(.cannotDecodeContentData) }
            prepared = result; preview = image; preparedItem = item
        } catch {
            guard !Task.isCancelled, selection == item else { return }
            self.error = tr("تعذر تجهيز الصورة. اختر صورة أخرى.", "Could not prepare the image. Choose another.")
        }
    }

    @MainActor private func save(remove: Bool) async {
        guard !saving, !preparing, viewer == auth.session?.user.id,
              remove || (selection == preparedItem && prepared != nil) else { return }
        saving = true; error = nil
        defer { saving = false }
        let client = SupabaseManager.shared.client
        do {
            let session = try await client.auth.session
            try CommentWriteIdentity.require(expected: viewer, actual: session.user.id)
            guard viewer == auth.session?.user.id else { return }
            var key: String? = nil
            if !remove {
                if let uploadedKey { key = uploadedKey }
                else if let data = prepared {
                    let boundary = UUID().uuidString
                    guard let endpoint = URL(string: "https://social.filmila.com/api/social-image") else { throw URLError(.badURL) }
                    var request = URLRequest(url: endpoint, timeoutInterval: 30)
                    request.httpMethod = "POST"
                    request.setValue("Bearer " + session.accessToken, forHTTPHeaderField: "Authorization")
                    request.setValue("multipart/form-data; boundary=" + boundary, forHTTPHeaderField: "Content-Type")
                    var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"kind\"\r\n\r\n\(kind.rawValue)\r\n--\(boundary)\r\nContent-Disposition: form-data; name=\"image\"; filename=\"photo.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n".utf8)
                    body.append(data); body.append(Data("\r\n--\(boundary)--\r\n".utf8))
                    request.httpBody = body
                    let (response, metadata) = try await URLSession.shared.data(for: request)
                    guard viewer == auth.session?.user.id, let http = metadata as? HTTPURLResponse,
                          (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
                    struct Uploaded: Decodable { let key: String }
                    let returned = try JSONDecoder().decode(Uploaded.self, from: response).key
                    guard SocialProfileMedia.isOwnedKey(returned, kind: kind, viewer: viewer) else { throw URLError(.badServerResponse) }
                    uploadedKey = returned; key = returned
                } else { throw URLError(.cannotDecodeContentData) }
            }
            try CommentWriteIdentity.require(expected: viewer, actual: try await client.auth.session.user.id)
            guard viewer == auth.session?.user.id else { return }
            // Explicit null removes only this field. Never rewrite a name, handle, or other media field.
            let column = kind == .avatar ? "avatar_url" : "cover_url"
            let value: AnyJSON = key.map { AnyJSON.string($0) } ?? .null
            let payload: [String: AnyJSON] = [column: value]
            struct Saved: Decodable { let user_id: UUID; let avatar_url: String?; let cover_url: String? }
            let rows: [Saved] = try await client.from("social_profiles").update(payload)
                .eq("user_id", value: viewer.uuidString).select("user_id,avatar_url,cover_url").execute().value
            guard viewer == auth.session?.user.id else { return }
            guard rows.count == 1, let row = rows.first, row.user_id == viewer,
                  (kind == .avatar ? row.avatar_url : row.cover_url) == key else { throw URLError(.badServerResponse) }
            if kind == .avatar { auth.applySocialAvatar(viewer: viewer, key: row.avatar_url) }
            onSaved(key)
            dismiss()
        } catch {
            guard viewer == auth.session?.user.id else { return }
            self.error = tr("تعذر حفظ الصورة. يمكنك إعادة المحاولة.", "Could not confirm the photo change. You can retry.")
        }
    }
}

struct NativeCinemaProfile: View {
    let presentedAsSheet: Bool
    init(presentedAsSheet: Bool = false, startEditing: Bool = false) {
        self.presentedAsSheet = presentedAsSheet
        _editingProfile = State(initialValue: startEditing)
    }
    @EnvironmentObject private var auth: AuthService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var profile: Profile?
    @State private var entries: [NativeCinemaEntry] = []
    @State private var libraryMovies: [SocialCuratedMovie] = []
    @State private var libraryFilms: [SocialAvailableFilm] = []
    @Environment(\.container) private var container
    @State private var primaryName: String?
    @State private var identitySaving = false
    @State private var loadedViewer: UUID?
    @State private var bio = ""
    @State private var error: String?
    @State private var libraryError = false
    @State private var loading = true
    @State private var notice: String?
    @State private var mediaKind: SocialProfileMedia.Kind?
    @State private var editingProfile = false
    @State private var newHandle = ""
    @FocusState private var bioFocused: Bool
    private struct Profile: Decodable { let user_id: UUID; let username: String; let display_name: String; let bio: String; let avatar_url: String?; let cover_url: String? }
    private func tr(_ ar: String, _ en: String) -> String { locale.language.languageCode?.identifier == "ar" ? ar : en }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let profile, profile.user_id == auth.session?.user.id {
                    CinemaProfileHeader(name: profile.display_name, username: profile.username,
                                        avatarKey: profile.avatar_url, coverKey: profile.cover_url, bio: profile.bio)
                    Button {
                        editingProfile.toggle()
                    } label: {
                        Label(editingProfile ? tr("إنهاء التعديل", "Finish editing") : tr("تعديل الملف الشخصي", "Edit profile"),
                              systemImage: "person.crop.circle.badge.pencil")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(.bordered).tint(FilmilaColors.cinemaCyan)
                        .disabled(identitySaving || loadedViewer != auth.session?.user.id)
                    if editingProfile {
                        HStack(spacing: 10) {
                            Button { mediaKind = .avatar } label: {
                                Label(tr("الصورة الشخصية", "Profile photo"), systemImage: "camera")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            Button { mediaKind = .cover } label: {
                                Label(tr("الغلاف", "Cover photo"), systemImage: "photo")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                        }.buttonStyle(.bordered).tint(FilmilaColors.textPrimary)
                            .disabled(identitySaving || loadedViewer != auth.session?.user.id)
                    }
                    if let notice {
                        Label(notice, systemImage: "checkmark.circle.fill")
                            .font(.filmilaCaption).foregroundStyle(FilmilaColors.cinemaCyan)
                    }
                    if let primaryName, primaryName != profile.display_name {
                        Text(tr("الاسم الأساسي الذي سيظهر للآخرين: ", "Primary name that will become public: ") + primaryName)
                        Text(tr("سيبقى اسمك الحالي حتى تؤكد اعتماد الاسم الأساسي.", "Your current name stays until you confirm the primary name."))
                            .font(.caption).foregroundStyle(.secondary)
                        Button(tr("أوافق على عرض اسمي الأساسي", "Confirm and publish my primary name")) {
                            Task { await adoptName() }
                        }.disabled(identitySaving || loadedViewer != auth.session?.user.id)
                    } else if primaryName != nil {
                        Text(tr("اسمك موحّد مع حساب فلميلا", "Name linked to your Filmila account"))
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(tr("تعذر التحقق من الاسم الأساسي. لم يتم تغيير اسمك.", "Primary name unavailable. Your name has not changed."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if editingProfile {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(tr("نبذة عنك", "Bio")).font(.filmilaTitleSm)
                        TextField(tr("اكتب نبذة قصيرة عنك", "Write a short bio"), text: $bio, axis: .vertical)
                            .lineLimit(3...5).focused($bioFocused).disabled(identitySaving)
                            .padding(12).background(FilmilaColors.background, in: RoundedRectangle(cornerRadius: 10))
                        Text("\(bio.count)/160").font(.caption.monospacedDigit())
                            .foregroundStyle(bio.count > 160 ? FilmilaColors.destructive : FilmilaColors.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        Button { bioFocused = false; Task { await save() } } label: {
                            HStack {
                                if identitySaving { ProgressView().tint(FilmilaColors.primaryActionForeground) }
                                Text(tr("حفظ النبذة", "Save bio"))
                            }
                        }.buttonStyle(FilmilaPrimaryButtonStyle())
                            .disabled(identitySaving || loadedViewer != auth.session?.user.id || bio.count > 160 || bio == profile.bio)
                    }.padding(16).background(FilmilaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 16))
                    }
                } else if loading {
                    ProgressView().frame(maxWidth: .infinity)
                } else if loadedViewer == auth.session?.user.id, loadedViewer != nil {
                    Text(tr("جهّز ملفك السينمائي", "Set up your cinema profile")).font(.filmilaTitleSm)
                    if let primaryName {
                        Text(tr("اسمك العام: ", "Public name: ") + primaryName)
                        Text(tr("اختر معرّفًا واحدًا للمجتمع لتعديل صورتك وغلافك. لا تحتاج إلى نشر منشور.", "Choose one community handle to edit your photo and cover. No post is required."))
                            .font(.filmilaCaption).foregroundStyle(FilmilaColors.textSecondary)
                        TextField(tr("اسم المستخدم", "Username"), text: $newHandle)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .textFieldStyle(.roundedBorder).disabled(identitySaving)
                        Text(tr("٣–٢٠ حرفًا إنجليزيًا أو رقمًا أو _، ويبدأ بحرف.", "3–20 English letters, digits or _, starting with a letter."))
                            .font(.filmilaCaption).foregroundStyle(FilmilaColors.textSecondary)
                        Button { Task { await createProfile() } } label: {
                            HStack {
                                if identitySaving { ProgressView().tint(.white) }
                                Text(tr("إنشاء الملف باسمي الأساسي", "Create profile with my primary name"))
                            }
                        }.buttonStyle(FilmilaPrimaryButtonStyle())
                            .disabled(identitySaving || normalizedHandle.range(of: "^[a-z][a-z0-9_]{2,19}$", options: .regularExpression) == nil)
                    } else {
                        Text(tr("تحقق من اسم حسابك الأساسي أولًا ثم أعد المحاولة.", "Check your primary account name first, then retry."))
                            .font(.filmilaCaption).foregroundStyle(FilmilaColors.textSecondary)
                        Button(tr("إعادة التحقق", "Retry")) { Task { await load() } }.disabled(identitySaving)
                    }
                }
                Divider()
                Text(tr("نشاط الأفلام في المجتمع", "Community film activity")).font(.headline)
                Text(tr("لإدارة أفلام فلميلا استخدم مكتبتك الأساسية. تظهر هنا أيضًا الاختيارات السابقة المحفوظة في المجتمع.", "Manage Filmila titles in your main library. Previously saved community selections also appear here."))
                    .font(.caption).foregroundStyle(FilmilaColors.textSecondary)
                if loading { ProgressView().frame(maxWidth: .infinity) }
                else if libraryError { Text(tr("المكتبة غير متاحة حاليًا", "Library unavailable")).font(.caption) }
                else {
                    if entries.isEmpty {
                        Text(tr("لا توجد اختيارات مجتمعية بعد", "No community selections yet"))
                            .font(.filmilaCaption).foregroundStyle(FilmilaColors.textSecondary)
                    } else {
                        if entries.contains(where: { $0.movie_id != nil && $0.favorite }) { shelf(tr("المفضلة", "Favorites"), entries.filter { $0.movie_id != nil && $0.favorite }) }
                        if entries.contains(where: { $0.movie_id != nil && $0.watchlist }) { shelf(tr("قائمة المشاهدة", "Watchlist"), entries.filter { $0.movie_id != nil && $0.watchlist }) }
                        if entries.contains(where: { $0.movie_id != nil && $0.watched }) { shelf(tr("شاهدتها", "Watched"), entries.filter { $0.movie_id != nil && $0.watched }) }
                        if entries.contains(where: { $0.movie_id != nil && $0.rating != nil }) { shelf(tr("التقييمات", "Ratings"), entries.filter { $0.movie_id != nil && $0.rating != nil }) }
                    }
                    if entries.contains(where: { $0.film_id != nil }) {
                        shelf(tr("اختيارات فلميلا السابقة", "Previous Filmila selections"), entries.filter { $0.film_id != nil })
                    }
                }
                Divider()
                NavigationLink {
                    BlockedUsersView()
                } label: {
                    Label(tr("الحسابات المحظورة", "Blocked accounts"), systemImage: "nosign")
                }
                if let error {
                    Text(error).font(.caption).foregroundStyle(FilmilaColors.destructive)
                }
                if libraryError || (error != nil && profile == nil) {
                    Button(tr("إعادة المحاولة", "Retry")) { Task { await load() } }
                        .disabled(loading || identitySaving)
                }
            }.padding(20)
        }.background(FilmilaColors.background).navigationTitle(tr("نشاطي السينمائي", "My cinema activity"))
            .environment(\.layoutDirection, locale.language.languageCode?.identifier == "ar" ? .rightToLeft : .leftToRight)
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                if presentedAsSheet {
                    ToolbarItem(placement: .cancellationAction) { Button(tr("إغلاق", "Close")) { dismiss() } }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(tr("تم", "Done")) { bioFocused = false }
                }
            }
            .sheet(item: $mediaKind) { kind in
                if let profile, profile.user_id == auth.session?.user.id {
                    SocialProfileImageEditor(kind: kind, viewer: profile.user_id,
                        previousKey: kind == .avatar ? profile.avatar_url : profile.cover_url) { key in
                        guard let current = self.profile, current.user_id == auth.session?.user.id else { return }
                        self.profile = Profile(user_id: current.user_id, username: current.username,
                            display_name: current.display_name, bio: current.bio,
                            avatar_url: kind == .avatar ? key : current.avatar_url,
                            cover_url: kind == .cover ? key : current.cover_url)
                        notice = tr("تم تحديث الصورة بنجاح", "Photo updated")
                    }
                }
            }
            .onChange(of: bio) { _ in notice = nil }
            .task { await load() }
            .onChange(of: auth.session?.user.id) { _ in dismiss() }
    }
    @MainActor private func load() async {
        guard let uid = auth.session?.user.id else { return }
        let c = SupabaseManager.shared.client
        loading = true; loadedViewer = nil; primaryName = nil; error = nil; libraryError = false
        defer { if uid == auth.session?.user.id { loading = false } }
        do {
            try CommentWriteIdentity.require(expected: uid, actual: try await c.auth.session.user.id)
            let rows: [Profile] = try await c.from("social_profiles").select("user_id,username,display_name,bio,avatar_url,cover_url").eq("user_id", value: uid.uuidString).execute().value
            guard !Task.isCancelled, uid == auth.session?.user.id else { return }
            let name = try? await PrimarySocialIdentity.read(uid, client: c)
            guard !Task.isCancelled, uid == auth.session?.user.id else { return }
            profile = rows.first; bio = profile?.bio ?? ""
            if let profile { auth.applySocialAvatar(viewer: uid, key: profile.avatar_url) }
            primaryName = name; loadedViewer = uid
        } catch {
            guard !Task.isCancelled, uid == auth.session?.user.id else { return }
            self.error = tr("تعذر تحميل الحساب", "Could not load profile")
        }
        do {
            let fetched: [NativeCinemaEntry] = try await c.from("social_cinema_library").select("id,movie_id,film_id,favorite,watchlist,watched,rating").eq("user_id", value: uid.uuidString).execute().value
            guard !Task.isCancelled, uid == auth.session?.user.id else { return }
            let movies = Array(Set(fetched.compactMap { $0.movie_id?.uuidString }))
            let films = Array(Set(fetched.compactMap { $0.film_id }))
            let fetchedMovies: [SocialCuratedMovie] = movies.isEmpty ? [] : try await c.from("social_movies").select("id,title,title_en,poster_key,release_year,synopsis,director,genre,discussion_prompt,is_featured").eq("is_published", value: true).in("id", values: movies).execute().value
            guard !Task.isCancelled, uid == auth.session?.user.id else { return }
            let fetchedFilms: [SocialAvailableFilm] = films.isEmpty ? [] : try await c.from("film_catalog").select("id,title,thumbnail_url,filmmaker,genre").eq("status", value: "approved").in("id", values: films.map { String($0) }).execute().value
            guard !Task.isCancelled, uid == auth.session?.user.id else { return }
            entries = fetched; libraryMovies = fetchedMovies; libraryFilms = fetchedFilms
        } catch {
            guard !Task.isCancelled, uid == auth.session?.user.id else { return }
            libraryError = true
        }
    }
    private func shelf(_ title: String, _ rows: [NativeCinemaEntry]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            if rows.isEmpty { Text(tr("لا توجد أفلام بعد", "No films yet")).font(.caption).foregroundStyle(.secondary) }
            else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(rows) { row in
                            if let movie = libraryMovies.first(where: { $0.id == row.movie_id }) {
                                NavigationLink {
                                    SocialCuratedMovieDetailView(movie: movie)
                                } label: {
                                    SocialMoviePoster(url: socialPosterURL(movie.poster_key), title: movie.title, subtitle: row.rating.map { "★ \($0)/5" })
                                        .frame(width: 110)
                                }.buttonStyle(.plain)
                            } else if let film = libraryFilms.first(where: { $0.id == row.film_id }) {
                                NavigationLink {
                                    FilmDetailView(filmId: film.id, container: container)
                                } label: {
                                    SocialMoviePoster(url: film.thumbnail_url, title: film.title, subtitle: row.rating.map { "★ \($0)/5" }).frame(width: 110)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }
    private var normalizedHandle: String { newHandle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    @MainActor private func createProfile() async {
        guard !identitySaving, profile == nil, let uid = loadedViewer, uid == auth.session?.user.id,
              let name = primaryName, normalizedHandle.range(of: "^[a-z][a-z0-9_]{2,19}$", options: .regularExpression) != nil else { return }
        identitySaving = true; error = nil
        defer { identitySaving = false }
        let handle = normalizedHandle
        let c = SupabaseManager.shared.client
        do {
            guard try await PrimarySocialIdentity.read(uid, client: c) == name,
                  uid == auth.session?.user.id else { throw PrimarySocialIdentity.Changed() }
            struct Create: Encodable { let user_id: UUID; let username: String; let display_name: String }
            try CommentWriteIdentity.require(expected: uid, actual: try await c.auth.session.user.id)
            try await c.from("social_profiles").insert(Create(user_id: uid, username: handle, display_name: name)).execute()
            guard uid == auth.session?.user.id else { return }
            await load()
            editingProfile = profile?.user_id == uid
        } catch {
            guard uid == auth.session?.user.id else { return }
            await load()
            if profile?.user_id == uid { editingProfile = true }
            else { self.error = tr("تعذر إنشاء الملف. تحقق من توفر اسم المستخدم وراجع اسمك الأساسي.", "Could not create your profile. Check handle availability and your primary name.") }
        }
    }

    @MainActor private func adoptName() async {
        guard !identitySaving, let uid = loadedViewer, uid == auth.session?.user.id,
              let profile, profile.user_id == uid, let name = primaryName, name != profile.display_name else { return }
        identitySaving = true
        defer { identitySaving = false }
        do {
            let draft = bio
            let hasDraft = draft != profile.bio
            try await PrimarySocialIdentity.adopt(viewer: uid, old: profile.display_name, proposed: name, client: SupabaseManager.shared.client)
            guard uid == auth.session?.user.id else { return }
            await load()
            if hasDraft, uid == auth.session?.user.id { bio = draft }
        } catch {
            guard uid == auth.session?.user.id else { return }
            await load()
            self.error = tr("تعذر اعتماد الاسم. حاول مجددًا.", "Could not adopt the name. Retry.")
        }
    }
    @MainActor private func save() async {
        guard !identitySaving, let uid = loadedViewer, uid == auth.session?.user.id,
              profile?.user_id == uid, bio.count <= 160 else { return }
        identitySaving = true
        defer { identitySaving = false }
        struct Edit: Encodable { let bio: String }
        let draft = bio
        error = nil; notice = nil
        do {
            let c = SupabaseManager.shared.client
            try CommentWriteIdentity.require(expected: uid, actual: try await c.auth.session.user.id)
            guard uid == auth.session?.user.id else { return }
            let rows: [Profile] = try await c.from("social_profiles").update(Edit(bio: draft))
                .eq("user_id", value: uid.uuidString).select("user_id,username,display_name,bio,avatar_url,cover_url").execute().value
            guard uid == auth.session?.user.id else { return }
            guard rows.count == 1, let saved = rows.first, saved.user_id == uid else { throw PrimarySocialIdentity.Changed() }
            profile = saved
            notice = tr("تم حفظ النبذة", "Bio saved")
        } catch {
            guard uid == auth.session?.user.id else { return }
            self.error = tr("تعذر حفظ النبذة", "Could not save bio")
        }
    }

}

private struct NativePublicCinemaProfile: View {
    let userID: UUID
    @EnvironmentObject private var auth: AuthService
    @Environment(\.locale) private var locale
    @State private var profile: Profile?
    @State private var posts: [Post] = []
    @State private var following = false
    @State private var blocked = false
    @State private var blockedIDs: Set<UUID> = []
    @State private var busy = false
    @State private var ready = false
    @State private var editing = false
    @State private var error: String?
    private struct Profile: Decodable { let username: String; let display_name: String; let bio: String?; let avatar_url: String?; let cover_url: String? }
    private struct Post: Decodable, Identifiable { let id: UUID; let content: String; let image_keys: [String]? }
    private struct Follow: Codable { let follower_id: UUID; let following_id: UUID }
    private func tr(_ ar: String, _ en: String) -> String { locale.language.languageCode?.identifier == "ar" ? ar : en }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if blocked { Text(tr("هذا الحساب محظور", "This account is blocked")) }
                else if let profile {
                    CinemaProfileHeader(name: profile.display_name, username: profile.username,
                                        avatarKey: profile.avatar_url, coverKey: profile.cover_url, bio: profile.bio)
                    if let uid = auth.session?.user.id {
                        if uid == userID {
                            Button { editing = true } label: {
                                Label(tr("تعديل الملف الشخصي", "Edit profile"), systemImage: "person.crop.circle.badge.pencil")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }.buttonStyle(.bordered).tint(FilmilaColors.cinemaCyan)
                        } else {
                            Button(following ? tr("إلغاء المتابعة", "Unfollow") : tr("متابعة", "Follow")) { Task { await toggle() } }
                                .buttonStyle(.borderedProminent).disabled(busy || !ready)
                        }
                    }
                    Divider()
                    Text(tr("المنشورات والانطباعات", "Posts and impressions")).font(.headline)
                    if posts.isEmpty { Text(tr("لا توجد منشورات بعد", "No posts yet")).foregroundStyle(.secondary) }
                    ForEach(posts) { post in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(post.content)
                            ForEach(post.image_keys ?? [], id: \.self) { key in
                                SocialPostImage(url: socialPosterURL(key))
                            }
                            NativeSocialEngagement(postID: post.id, blocked: blockedIDs)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
                            .overlay(alignment: .bottom) { Divider() }
                    }
                } else if error == nil {
                    ProgressView()
                        .accessibilityLabel(Text(tr("جارٍ تحميل الملف السينمائي", "Loading cinema profile")))
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                if let error { Text(error).font(.caption).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(FilmilaColors.background.ignoresSafeArea())
        .navigationTitle(tr("الملف السينمائي", "Cinema profile"))
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $editing, onDismiss: { Task { await load() } }) {
                NavigationStack { NativeCinemaProfile(presentedAsSheet: true, startEditing: true) }
                    .environment(\.layoutDirection, locale.language.languageCode?.identifier == "ar" ? .rightToLeft : .leftToRight)
            }
            .task(id: auth.session?.user.id) { await load() }
    }
    @MainActor private func load() async {
        ready = false; profile = nil; posts = []; blocked = false; blockedIDs = []; following = false; error = nil
        let viewer = auth.session?.user.id
        let c = SupabaseManager.shared.client
        do {
            if let uid = viewer {
                try CommentWriteIdentity.require(expected: uid, actual: try await c.auth.session.user.id)
                let hidden = try await ForumSafetyService.shared.hiddenAuthors()
                guard !Task.isCancelled, viewer == auth.session?.user.id else { return }
                blockedIDs = hidden
                blocked = hidden.contains(userID)
                if blocked { return }
                let follows: [Follow] = try await c.from("social_follows").select("follower_id,following_id").eq("follower_id", value: uid.uuidString).eq("following_id", value: userID.uuidString).execute().value
                guard !Task.isCancelled, viewer == auth.session?.user.id else { return }
                following = !follows.isEmpty
            }
            let profiles: [Profile] = try await c.from("social_profiles").select("username,display_name,bio,avatar_url,cover_url").eq("user_id", value: userID.uuidString).execute().value
            guard !Task.isCancelled, viewer == auth.session?.user.id else { return }
            guard let fetched = profiles.first else { error = tr("الحساب غير متاح", "Profile unavailable"); return }
            let fetchedPosts: [Post] = try await c.from("social_posts").select("id,content,image_keys").eq("user_id", value: userID.uuidString).order("created_at", ascending: false).limit(50).execute().value
            guard !Task.isCancelled, viewer == auth.session?.user.id else { return }
            profile = fetched; posts = fetchedPosts; ready = true
        } catch {
            guard !Task.isCancelled, viewer == auth.session?.user.id else { return }
            self.error = tr("تعذر تحميل الملف", "Could not load profile")
        }
    }
    @MainActor private func toggle() async {
        guard let uid = auth.session?.user.id, uid != userID, ready, !busy, !blocked else { return }
        busy = true; defer { busy = false }
        do {
            let c = SupabaseManager.shared.client
            try CommentWriteIdentity.require(expected: uid, actual: try await c.auth.session.user.id)
            guard uid == auth.session?.user.id else { return }
            if following { try await c.from("social_follows").delete().eq("follower_id", value: uid.uuidString).eq("following_id", value: userID.uuidString).execute() }
            else { try await c.from("social_follows").insert(Follow(follower_id: uid, following_id: userID)).execute() }
            guard uid == auth.session?.user.id else { return }
            await load()
        } catch {
            guard uid == auth.session?.user.id else { return }
            self.error = tr("تعذر تحديث المتابعة", "Could not update follow")
        }
    }
}


// This decorative preview has no AVPlayerViewController, so it cannot present
// full-screen controls or override the root screen's status-bar appearance.
private struct CommunityInlineVideoLayer: UIViewRepresentable {
    let player: AVQueuePlayer

    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer? { layer as? AVPlayerLayer }
    }

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.playerLayer?.videoGravity = .resizeAspect
        view.playerLayer?.player = player
        return view
    }

    func updateUIView(_ view: LayerView, context: Context) {
        if view.playerLayer?.player !== player { view.playerLayer?.player = player }
    }

    static func dismantleUIView(_ view: LayerView, coordinator: ()) {
        view.playerLayer?.player = nil
    }
}

private struct CommunityEditorialVideo: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.mainTabSelection) private var mainTabSelection
    @Environment(\.locale) private var locale
    @State private var player = AVQueuePlayer()
    @State private var looper: AVPlayerLooper?
    @State private var muted = true
    @State private var visible = false
    @State private var hasVideo = false
    @State private var videoUnavailable = false
    @State private var attempt = UUID()

    private var activeTab: Bool { mainTabSelection?.wrappedValue == nil || mainTabSelection?.wrappedValue == 4 }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.black
            CommunityInlineVideoLayer(player: player)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            if !hasVideo {
                ZStack {
                    LinearGradient(colors: [FilmilaColors.surfaceElevated, FilmilaColors.background], startPoint: .topLeading, endPoint: .bottomTrailing)
                    VStack(spacing: 10) {
                        Image("FilmilaLogo").resizable().scaledToFit().frame(width: 38, height: 44)
                        if videoUnavailable {
                            Button(locale.language.languageCode?.identifier == "ar" ? "إعادة تشغيل المعاينة" : "Retry preview") {
                                startVideo()
                            }.font(.filmilaCaptionMd).buttonStyle(.bordered)
                        } else {
                            ProgressView().tint(FilmilaColors.cinemaCyan)
                        }
                    }
                }
            }
            VStack {
                HStack {
                    Label(locale.language.languageCode?.identifier == "ar" ? "فلميلا ريلز" : "Filmila Reels", systemImage: "circle.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color(hex: "#FF8795"))
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(Color.black.opacity(0.76), in: Capsule())
                    Spacer(minLength: 0)
                }
                Spacer(minLength: 0)
            }.padding(12).allowsHitTesting(false)
            Button {
                muted.toggle()
                player.isMuted = muted
            } label: {
                Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.black.opacity(0.6), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(muted ? (locale.language.languageCode?.identifier == "ar" ? "تشغيل الصوت" : "Unmute") : (locale.language.languageCode?.identifier == "ar" ? "كتم الصوت" : "Mute")))
            .padding(12)
        }
        .onAppear {
            visible = true
            if looper == nil { startVideo() }
            if scenePhase == .active && activeTab { player.play() }
        }
        .onDisappear {
            visible = false
            hasVideo = false
            player.pause()
            looper?.disableLooping()
            looper = nil
            player.removeAllItems()
        }
        .task(id: visible && activeTab && scenePhase == .active ? attempt : nil) {
            guard visible, activeTab, scenePhase == .active, !hasVideo else { return }
            for _ in 0..<40 {
                guard !Task.isCancelled else { return }
                if player.currentItem?.status == .failed || looper?.status == .failed { break }
                if player.currentItem?.status == .readyToPlay, player.timeControlStatus == .playing {
                    hasVideo = true; videoUnavailable = false; return
                }
                do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
            }
            guard !Task.isCancelled else { return }
            videoUnavailable = true
            player.pause()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active && visible && activeTab { player.play() }
            else { player.pause() }
        }
        .onChange(of: activeTab) { active in
            if active && visible && scenePhase == .active { player.play() }
            else { player.pause() }
        }
    }
    private func startVideo() {
        player.pause()
        looper?.disableLooping()
        looper = nil
        player.removeAllItems()
        hasVideo = false; videoUnavailable = false
        guard let url = URL(string: "https://www.filmila.com/images/videobackgraound.mp4") else { return }
        player.isMuted = muted
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        attempt = UUID()
        if visible && activeTab && scenePhase == .active { player.play() }
    }

}
