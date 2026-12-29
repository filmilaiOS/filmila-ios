import SwiftUI
import UIKit

struct FilmHeroView: View {
    let film: Film
    let container: AppContainer
    var averageRating: Double = 0
    var ratingCount: Int = 0
    var filmmaker: FilmmakerProfile?
    var showsDirector: Bool = true

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var ambientTone = FilmilaColors.background
    private let directorAvatarSize: CGFloat = 52

    private var heroTitleFont: Font {
        // Same Arabic/system and Latin/editorial hierarchy as Home.
        let usesArabicScript = film.displayTitle.unicodeScalars.contains {
            (0x0600...0x06FF).contains($0.value) || (0x0750...0x077F).contains($0.value) ||
            (0x08A0...0x08FF).contains($0.value)
        }
        return .system(.largeTitle, design: usesArabicScript ? .default : .serif).weight(.bold)
    }

    private var durationText: String? {
        film.formattedDurationForListing
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            heroBanner

            if showsDirector, let filmmaker {
                directorSection(filmmaker)
            }
        }
    }

    private var heroBanner: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .aspectRatio(1.58, contentMode: .fit)
                .overlay {
                    GeometryReader { geometry in
                        ZStack {
                            CachedAsyncImage(url: film.thumbnailUrl, cinematicArtwork: true, onArtworkTone: { ambientTone = $0 })
                                .frame(width: geometry.size.width, height: geometry.size.height)
                                .clipped()
                            LinearGradient(stops: [
                                .init(color: .black.opacity(0.04), location: 0),
                                .init(color: .black.opacity(0.12), location: 0.42),
                                .init(color: FilmilaColors.background.opacity(0.75), location: 0.82),
                                .init(color: ambientTone, location: 1)
                            ], startPoint: .top, endPoint: .bottom)
                        }
                        .clipped()
                    }
                }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 9) {
                Text(film.displayTitle)
                    .font(heroTitleFont)
                    .foregroundStyle(FilmilaColors.textPrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { heroMetadata }
                    VStack(alignment: .leading, spacing: 6) { heroMetadata }
                }
                .font(.filmilaCaptionMd)
                .foregroundStyle(FilmilaColors.textSecondary)
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, typeSize.isAccessibilitySize ? 8 : -22)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            LinearGradient(colors: [ambientTone, ambientTone, FilmilaColors.background],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    @ViewBuilder
    private var heroMetadata: some View {
        if let genre = film.localizedGenreLabel {
            Text(genre)
                .foregroundStyle(FilmilaColors.cinemaCyan)
        }
        if let durationText {
            Text(durationText)
                .foregroundStyle(FilmilaColors.textSecondary)
        }
        if Film.hasDisplayableAverageRating(averageRating) {
            Label(Film.formattedAverageRating(averageRating), systemImage: "star.fill")
                .font(.filmilaCaptionMd.monospacedDigit())
                .foregroundStyle(FilmilaColors.cinemaCyan)
                .accessibilityLabel(heroRatingAccessibilityLabel)
        }
    }

    func directorSection(_ profile: FilmmakerProfile) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "person.crop.circle")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(FilmilaColors.accent)
                    .accessibilityHidden(true)
                Text(AppLanguageController.shared.localized("detail_director"))
                    .font(.filmilaTitle)
                    .foregroundStyle(FilmilaColors.textPrimary)
                    .accessibilityAddTraits(.isHeader)
            }

            NavigationLink {
                DirectorProfileView(directorId: profile.id, container: container)
            } label: {
                HStack(spacing: 12) {
                    DirectorAvatarView(
                        urlString: profile.resolvedAvatarURL,
                        initials: filmmakerInitials(profile),
                        size: directorAvatarSize
                    )
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 5) {
                        Text(filmmakerDisplayName(profile))
                            .font(.filmilaBodyMedium)
                            .foregroundStyle(FilmilaColors.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)

                        Text(String(localized: "detail_view_profile"))
                            .font(.filmilaCaptionMd)
                            .foregroundStyle(FilmilaColors.cinemaCyan)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Image(systemName: "chevron.forward")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(FilmilaColors.textMuted)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 52)
                .padding(12)
                .background(FilmilaColors.surface, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(FilmilaColors.cardBorder))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(filmmakerDisplayName(profile)))
            .accessibilityHint(Text(AppLanguageController.shared.localized("detail_director_profile_hint")))
        }
        .padding(.horizontal, 20)
    }

    private var heroRatingAccessibilityLabel: Text {
        if ratingCount > 0 {
            return Text(String(format: String(localized: "detail_rating_average_format"), averageRating, ratingCount))
        }
        return Text(Film.formattedAverageRating(averageRating))
    }

    private func filmmakerDisplayName(_ profile: FilmmakerProfile) -> String {
        let trimmed = profile.displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty, !trimmed.contains("@"), !trimmed.lowercased().hasPrefix("system:") { return trimmed }
        return film.publicFilmmakerDisplayName ?? AppLanguageController.shared.localized("detail_director_fallback")
    }

    private func filmmakerInitials(_ profile: FilmmakerProfile) -> String {
        let source = filmmakerDisplayName(profile)
        let parts = source.split(separator: " ").map(String.init)
        if parts.count >= 2 {
            return "\(parts[0].prefix(1))\(parts[1].prefix(1))".uppercased()
        }
        return String(source.prefix(2)).uppercased()
    }
}

// MARK: - Director avatar (explicit sizing; initials only when URL is absent)

private struct DirectorAvatarView: View {
    let urlString: String?
    let initials: String
    let size: CGFloat

    @State private var loadedImage: UIImage?
    @State private var didFail = false

    private var normalizedURLString: String? {
        guard let raw = urlString?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        return raw
    }

    private var remoteURL: URL? {
        guard let normalizedURLString,
              let url = URL(string: normalizedURLString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else { return nil }
        return url
    }

    private var shouldShowInitials: Bool {
        normalizedURLString == nil || remoteURL == nil
    }

    var body: some View {
        ZStack {
            if shouldShowInitials {
                initialsCircle
            } else if let loadedImage {
                Image(uiImage: loadedImage)
                    .resizable()
                    .scaledToFill()
            } else if didFail {
                Circle()
                    .fill(FilmilaColors.surfaceElevated)
                    .overlay {
                        Image(systemName: "person.fill")
                            .font(.system(size: size * 0.34, weight: .medium))
                            .foregroundStyle(FilmilaColors.textMuted)
                    }
            } else {
                Circle()
                    .fill(FilmilaColors.surfaceElevated)
                    .overlay {
                        ProgressView()
                            .tint(FilmilaColors.accent)
                    }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay {
            Circle()
                .stroke(FilmilaColors.surfaceBright.opacity(0.85), lineWidth: 2)
        }
        .task(id: normalizedURLString) {
            await loadImageIfNeeded()
        }
    }

    private var initialsCircle: some View {
        Circle()
            .fill(FilmilaColors.surfaceElevated)
            .overlay {
                Text(initials)
                    .font(.system(size: size * 0.32, weight: .semibold, design: .rounded))
                    .foregroundStyle(FilmilaColors.accent)
            }
    }

    @MainActor
    private func loadImageIfNeeded() async {
        loadedImage = nil
        didFail = false
        guard let remoteURL else { return }
        do {
            let image = try await FilmImageLoader.shared.image(url: remoteURL, pixels: 256)
            try Task.checkCancellation()
            loadedImage = image
        } catch {
            if !Task.isCancelled { didFail = true }
        }
    }
}

#if DEBUG
#Preview {
    FilmHeroView(
        film: Film(
            id: 1,
            title: "Sample",
            description: "Desc",
            thumbnailUrl: "https://picsum.photos/seed/hero/1600/900",
            price: 0,
            status: .approved,
            genre: "Sci-Fi",
            duration: 7500,
            viewCount: 0,
            averageRating: 4.5,
            filmmaker: "megrenfilms@gmail.com",
            createdAt: Date()
        ),
        container: PreviewContainer(),
        averageRating: 4.5,
        ratingCount: 12,
        filmmaker: FilmmakerProfile(
            id: UUID(),
            displayName: "Megren Faleh",
            avatarUrl: "https://picsum.photos/seed/director/200/200"
        )
    )
    .preferredColorScheme(.dark)
}
#endif
