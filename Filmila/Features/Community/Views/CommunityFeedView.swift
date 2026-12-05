import SwiftUI

struct CommunityFeedView: View {
    @StateObject private var vm: CommunityFeedViewModel
    @Environment(\.container) private var container
    @Environment(\.locale) private var locale
    @State private var section: Section?
    @State private var categoryID: Int?
    private enum Section { case films, discussions }
    private let lavender = Color(red: 0.77, green: 0.67, blue: 0.93)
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
        VStack(spacing: 18) {
            VStack(spacing: 8) {
                (Text("Filmila ").foregroundColor(FilmilaColors.textPrimary) + Text("Hub").foregroundColor(lavender))
                    .font(.system(size: 34, weight: .bold))
                    .environment(\.layoutDirection, .leftToRight)
                Text(tr("مجتمع صناع الأفلام القصيرة", "Short film community"))
                    .font(.title3.weight(.semibold))
                Text(tr("مساحة سينمائية، خارج الشاشة", "Cinema beyond the screen"))
                    .font(.subheadline)
                    .foregroundStyle(lavender)
            }
            .multilineTextAlignment(.center)
            .padding(.bottom, 8)
            entry(.films, title: tr("نادي الأفلام", "Film Club"), subtitle: tr("أفلام وانطباعات المشاهدين", "Films and viewer impressions"), image: "https://k.top4top.io/p_3721l13w43.png")
            entry(.discussions, title: tr("ساحات النقاش", "Discussions"), subtitle: tr("أفكار وتجارب ونقاشات سينمائية", "Ideas, experiences and conversations"), image: "https://a.top4top.io/p_3721yjqim5.png")
        }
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
