import SwiftUI
import Supabase
import PhotosUI
import UIKit

struct CommunityFeedView: View {
    @StateObject private var vm: CommunityFeedViewModel
    @Environment(\.container) private var container
    @Environment(\.locale) private var locale
    @State private var section: Section?
    @State private var categoryID: Int?
    private enum Section { case films, discussions }
    private let lavender = FilmilaColors.accent
    @State private var newestFirst = true
    @EnvironmentObject private var auth: AuthService
    @State private var socialPosts: [SocialPost] = []
    @State private var socialMembers: [SocialMember] = []
    @State private var socialError: String?
    @State private var socialLoading = false
    @State private var composing = false
    @State private var draft = ""
    @State private var handle = ""
    @State private var displayName = ""
    @State private var publishing = false
    @State private var publishError: String?
    @State private var needsProfile = false
    @State private var photo: PhotosPickerItem?
    @State private var photoData: Data?
    private var client: SupabaseClient { SupabaseManager.shared.client }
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
                    socialFeed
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
        .task { await vm.load(); await loadSocial() }
        .refreshable { await vm.load(); await loadSocial() }
        .sheet(isPresented: $composing) { composer }
        .onChange(of: photo) { item in
            Task { photoData = try? await item?.loadTransferable(type: Data.self) }
        }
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
                shortcut(tr("سوشل", "Social"), icon: "square.grid.2x2") { section = nil; Task { await loadSocial() } }
            }
            Button { openComposer() } label: {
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

    private struct SocialPost: Decodable, Identifiable {
        let id: UUID
        let user_id: UUID
        let content: String
        let created_at: String
        let image_keys: [String]?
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
        socialLoading = true
        defer { socialLoading = false }
        do {
            let rows: [SocialPost] = try await client.from("social_posts")
                .select("id,user_id,content,created_at,image_keys").order("created_at", ascending: false).limit(50).execute().value
            let blocked = (try? await ForumSafetyService.shared.blockedIds()) ?? []
            let visible = rows.filter { !blocked.contains($0.user_id) }
            let ids = Array(Set(visible.map { $0.user_id.uuidString }))
            let members: [SocialMember] = ids.isEmpty ? [] : try await client.from("social_profiles")
                .select("user_id,username,display_name,avatar_url").in("user_id", values: ids).execute().value
            socialMembers = members
            socialPosts = visible
            socialError = nil
        } catch { socialError = tr("تعذر تحميل منشورات سوشل", "Could not load Social posts") }
    }
    private var socialFeed: some View {
        LazyVStack(spacing: 12) {
            if socialLoading && socialPosts.isEmpty { ProgressView() }
            if let socialError {
                Text(socialError).foregroundStyle(FilmilaColors.textSecondary)
                Button(tr("إعادة المحاولة", "Retry")) { Task { await loadSocial() } }
            } else if socialPosts.isEmpty && !socialLoading {
                Text(tr("كن أول من يشارك", "Be the first to post")).foregroundStyle(FilmilaColors.textSecondary).padding()
            }
            ForEach(newestFirst ? socialPosts : Array(socialPosts.reversed())) { post in
                let member = socialMembers.first { $0.user_id == post.user_id }
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        if let key = member?.avatar_url {
                            CachedAsyncImage(url: imageURL(key)).frame(width: 38, height: 38).clipShape(Circle())
                        } else { Image(systemName: "person.crop.circle.fill").font(.system(size: 36)).foregroundStyle(lavender) }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(member?.display_name ?? tr("عضو فلميلا", "Filmila member")).font(.subheadline.bold())
                            if let member { Text("@" + member.username).font(.caption).foregroundStyle(FilmilaColors.textSecondary) }
                        }
                        Spacer()
                        ShareLink(item: post.content) { Image(systemName: "square.and.arrow.up") }
                    }
                    Text(post.content).font(.body).frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(Array((post.image_keys ?? []).enumerated()), id: \.offset) { entry in
                        CachedAsyncImage(url: imageURL(entry.element), contentMode: .fit).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }.padding(14).background(FilmilaColors.surface, in: RoundedRectangle(cornerRadius: 16))
            }
        }
    }
    private func openComposer() {
        publishError = nil
        needsProfile = false
        composing = true
    }
    private var composer: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                if auth.session == nil {
                    Text(tr("سجل دخولك بحساب فلميلا أولاً", "Sign in to Filmila first"))
                } else {
                    if needsProfile {
                        Text(tr("اختر اسمك في سوشل", "Set up your Social profile")).font(.headline)
                        TextField(tr("الاسم الظاهر", "Display name"), text: $displayName).textFieldStyle(.roundedBorder)
                        TextField("username", text: $handle).textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
                    }
                    TextEditor(text: $draft).scrollContentBackground(.hidden).frame(minHeight: 150, maxHeight: 220)
                        .padding(8).background(FilmilaColors.surface, in: RoundedRectangle(cornerRadius: 12))
                    HStack {
                        PhotosPicker(selection: $photo, matching: .images) { Label(tr("إضافة صورة", "Add photo"), systemImage: "photo") }
                        Spacer()
                        Text("\(draft.count)/2000").font(.caption)
                    }
                    if let photoData, let image = UIImage(data: photoData) {
                        Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 120)
                        Button(tr("إزالة الصورة", "Remove photo")) { photo = nil; self.photoData = nil }
                    }
                }
                if let publishError { Text(publishError).font(.caption).foregroundStyle(FilmilaColors.destructive) }
                Spacer()
            }.padding(20).background(FilmilaColors.background)
            .navigationTitle(tr("منشور جديد", "New post")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("إلغاء", "Cancel")) { composing = false }.disabled(publishing) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("نشر", "Post")) { Task { await publish() } }
                        .disabled(publishing || auth.session == nil || draft.count > 2000 || (draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && photoData == nil))
                }
            }.interactiveDismissDisabled(publishing)
        }.tint(lavender)
    }
    @MainActor private func publish() async {
        guard !publishing else { return }
        publishing = true
        defer { publishing = false }
        publishError = nil
        do {
            let session = try await client.auth.session
            let id = session.user.id
            let profiles: [SocialMember] = try await client.from("social_profiles").select("user_id,username,display_name,avatar_url").eq("user_id", value: id.uuidString).limit(1).execute().value
            if profiles.isEmpty {
                if !needsProfile { needsProfile = true; return }
                let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
                let username = handle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !name.isEmpty, name.count <= 40, username.range(of: "^[a-z0-9_]{3,20}$", options: .regularExpression) != nil else {
                    publishError = tr("تحقق من الاسم واسم المستخدم", "Check your name and username"); return
                }
                struct Profile: Encodable { let user_id: UUID; let username: String; let display_name: String }
                try await client.from("social_profiles").insert(Profile(user_id: id, username: username, display_name: name)).execute()
            }
            var keys: [String] = []
            if let photoData {
                guard let data = UIImage(data: photoData)?.jpegData(compressionQuality: 0.7), data.count <= 3_500_000 else {
                    publishError = tr("الصورة كبيرة أو غير صالحة", "Image too large or invalid"); return
                }
                let boundary = UUID().uuidString
                var request = URLRequest(url: URL(string: "https://social.filmila.com/api/social-image")!)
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
                keys = [try JSONDecoder().decode(Uploaded.self, from: response).key]
            }
            struct NewPost: Encodable { let user_id: UUID; let content: String; let image_keys: [String] }
            try await client.from("social_posts").insert(NewPost(user_id: id, content: draft.trimmingCharacters(in: .whitespacesAndNewlines), image_keys: keys)).execute()
            draft = ""; photo = nil; photoData = nil; composing = false
            newestFirst = true
            await loadSocial()
        } catch { publishError = tr("تعذر النشر، تحقق من حسابك وحاول مرة أخرى", "Could not publish. Check your account and retry.") }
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
