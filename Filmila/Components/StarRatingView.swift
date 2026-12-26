import SwiftUI

struct StarRatingView: View {
    @Binding var rating: Int
    var maxStars: Int = 5
    var isInteractive: Bool = false

    var body: some View {
        if isInteractive {
            HStack(spacing: 4) {
                ForEach(1...maxStars, id: \.self) { star in
                    Button { rating = star } label: {
                        icon(star)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(String(format: String(localized: "rating_value"), star, maxStars)))
                    .accessibilityAddTraits(star == rating ? .isSelected : [])
                }
            }
        } else {
            HStack(spacing: 4) {
                ForEach(1...maxStars, id: \.self) { star in icon(star) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(String(localized: "detail_rating_accessibility")))
            .accessibilityValue(Text(String(format: String(localized: "rating_value"), rating, maxStars)))
        }
    }

    private func icon(_ star: Int) -> some View {
        Image(systemName: star <= rating ? "star.fill" : "star")
            .font(.filmilaIconRating)
            .foregroundStyle(star <= rating ? FilmilaColors.cinemaCyan : FilmilaColors.textMuted)
    }
}

#if DEBUG
#Preview {
    VStack {
        StarRatingView(rating: .constant(3), isInteractive: false)
        StarRatingView(rating: .constant(0), isInteractive: true)
    }
    .padding()
    .background(FilmilaColors.background)
    .preferredColorScheme(.dark)
}
#endif
