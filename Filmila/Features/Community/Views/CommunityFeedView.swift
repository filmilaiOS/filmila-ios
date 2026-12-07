import SwiftUI

struct CommunityFeedView: View {
    @StateObject private var vm: CommunityFeedViewModel
    @Environment(\.container) private var container
    @Environment(\.locale) private var locale
    @State private var section: Section?
    @State private var categoryID: Int?
    private enum Section { case films, discussions }
    private let lavender = FilmilaColors.accent
    @State private var newestFirst = true
    @Environment(\.openURL) private var openURL
    private var ar: Bool { locale.language.languageCode?.identifier == "ar" }
    private func tr(_ arabic: String, _ english: String) -> String { ar ? arabic : english }

    init(container: AppContainer) {
        _vm = StateObject(wrappedValue: CommunityFeedViewModel(container: container))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let section {
                    Button {
                        self.section = nil
                        categoryID = nil
                    } label: {
                        Label("Filmila Hub", systemImage: "chevron.backward")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(lavender)
                    }
                    .buttonStyle(.plain)
                    Text(section == .films ? tr("نادي الأفلام", "Film Club") : tr("ساحات النقاش", "Discussions"))
                        .font(.largeTitle.bold())
                    if section == .discussions { filters }
                    content(section)
                } else {
                    landing
                    content(.discussions)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 20)
            .padding(.bottom, 24)
            .frame(maxWidth: 650)
            .frame(maxWidth: .infinity)
        }
        .background(FilmilaColors.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .tint(lavender)
        .task { await vm.load() }
        .refreshable { await vm.load() }
    }

    private var landing: some View {
        VStack(alignment: .leading, spacing: 16) {
            ZStack(alignment: .leading) {
                CachedAsyncImage(url: "https://k.top4top.io/p_3721l13w43.png")
                    .frame(height: 172)
                    .clipped()
                LinearGradient(colors: [FilmilaColors.background, FilmilaColors.background.opacity(0.72), .clear], startPoint: .leading, endPoint: .trailing)
                VStack(alignment: .leading, spacing: 8) {
                    Text("FILMILA SOCIAL").font(.caption.weight(.semibold)).tracking(3).foregroundStyle(lavender)
                    Text(tr("مجتمع فلميلا", "Filmila Community")).font(.title.bold())
                    Text(tr("مساحة للنقاش ومشاركة الآراء واكتشاف الأفلام", "Discuss, share and discover films"))
                        .font(.subheadline).foregroundStyle(FilmilaColors.textSecondary)
                    Button {
                        section = .discussions
                    } label: {
                        Label(tr("استكشف المجتمع", "Explore community"), systemImage: "arrow.forward")
                            .font(.subheadline.weight(.semibold))
                            .padding(9)
                            .overlay(Capsule().stroke(lavender, lineWidth: 1))
                    }.buttonStyle(.plain).foregroundStyle(lavender)
                }.padding(16)
            }
            .frame(height: 172)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(FilmilaColors.cardBorder))
            HStack(spacing: 8) {
                shortcut(tr("الأحدث", "Latest"), icon: "flame", selected: true) { newestFirst = true; categoryID = nil }
                shortcut(tr("النقاشات", "Discussions"), icon: "bubble.left.and.bubble.right") { section = .discussions }
                shortcut(tr("نادي الأفلام", "Film Club"), icon: "film") { section = .films }
                shortcut(tr("سوشل", "Social"), icon: "square.grid.2x2") { openSocial() }
            }
            Button { openSocial() } label: {
                HStack(spacing: 12) {
                    Image(systemName: "person.crop.circle").font(.title2).foregroundStyle(lavender)
                    Text(tr("وش يدور في بالك عن السينما؟", "What's on your mind about cinema?"))
                        .font(.subheadline).foregroundStyle(FilmilaColors.textSecondary)
                    Spacer(minLength: 0)
                    Image(systemName: "photo").foregroundStyle(FilmilaColors.textSecondary)
                    Text(tr("نشر", "Post")).font(.caption.bold()).padding(.horizontal, 12).padding(.vertical, 9)
                        .background(lavender, in: Capsule()).foregroundStyle(.white)
                }.padding(12).background(FilmilaColors.surface, in: RoundedRectangle(cornerRadius: 16))
            }.buttonStyle(.plain)
            HStack {
                Button { newestFirst = true } label: {
                    Text(tr("الأحدث", "Latest")).foregroundStyle(newestFirst ? FilmilaColors.textPrimary : FilmilaColors.textSecondary)
                }
                Spacer()
                Button { newestFirst = false } label: {
                    Text(tr("الأقدم", "Oldest")).foregroundStyle(!newestFirst ? FilmilaColors.textPrimary : FilmilaColors.textSecondary)
                }
                Spacer()
                Button { section = .discussions } label: { Image(systemName: "slider.horizontal.3") }
            }.font(.subheadline.weight(.semibold)).buttonStyle(.plain)
            Rectangle().fill(lavender).frame(height: 2)
        }
    }

    private func openSocial() {
        if let url = URL(string: "https://social.filmila.com") { openURL(url) }
    }

    private func shortcut(_ title: String, icon: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 21))
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(selected ? lavender : FilmilaColors.textPrimary)
            .frame(maxWidth: .infinity).frame(height: 68)
            .background(selected ? FilmilaColors.accentSubtle : FilmilaColors.surface, in: RoundedRectangle(cornerRadius: 14))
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
                    filter(category.id, categoryName(category.name))
                }
            }
        }
    }

    private func filter(_ id: Int?, _ title: String) -> some View {
        Button { categoryID = id } label: {
            Text(title)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .foregroundStyle(categoryID == id ? Color.black : FilmilaColors.textPrimary)
                .background(categoryID == id ? lavender : FilmilaColors.surface, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func categoryName(_ name: String) -> String {
        guard ar else { return name }
        return ["General": "نقاش عام", "Filmmaking": "صناعة الأفلام", "Film Ideas": "أفكار الأفلام", "Screenwriting": "كتابة السيناريو", "Film Analysis": "تحليل الأفلام", "Acting & Casting": "التمثيل", "Announcements": "الإعلانات", "Collaborations": "التعاون", "Reviews": "المراجعات"][name] ?? name
    }

    @ViewBuilder private func content(_ section: Section) -> some View {
        let posts = vm.posts.filter { post in
            section == .films ? post.isFilmClub : !post.isFilmClub && (categoryID == nil || post.categoryId == categoryID)
        }.sorted { a, b in
            let first = a.createdAt ?? .distantPast
            let second = b.createdAt ?? .distantPast
            return newestFirst ? first > second : first < second
        }
        if vm.isLoading && vm.posts.isEmpty {
            ProgressView().frame(maxWidth: .infinity).padding(40)
        } else if let error = vm.errorMessage {
            VStack(spacing: 12) {
                Text(error).font(.subheadline)
                Button(tr("إعادة المحاولة", "Retry")) { Task { await vm.load() } }
            }.frame(maxWidth: .infinity).padding(24)
        } else if posts.isEmpty {
            Text(tr("لا توجد منشورات بعد", "No posts yet"))
                .foregroundStyle(FilmilaColors.textSecondary)
                .frame(maxWidth: .infinity).padding(32)
        } else if section == .films {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], alignment: .leading, spacing: 20) {
                ForEach(posts) { post in
                    ZStack(alignment: .topTrailing) {
                        NavigationLink {
                            PostDetailView(postId: post.id, container: container)
                                .toolbar(.hidden, for: .tabBar)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                Color.clear.aspectRatio(2.0 / 3.0, contentMode: .fit)
                                    .overlay { CachedAsyncImage(url: post.imageUrl, contentMode: .fit) }
                                    .background(FilmilaColors.surface)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                Text(post.title).font(.subheadline.weight(.semibold))
                                    .foregroundStyle(FilmilaColors.textPrimary)
                                    .lineLimit(3)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain)
                        safety(post)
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
            Task { await vm.load() }
        }
        .background(FilmilaColors.surface, in: Circle())
        .padding(6)
    }
}
