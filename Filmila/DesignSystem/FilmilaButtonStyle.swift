import SwiftUI

struct FilmilaPrimaryButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = 25

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(FilmilaColors.primaryActionForeground)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 50)
            .background(FilmilaColors.primaryActionFill)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeInOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct FilmilaSecondaryButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = 12
    var height: CGFloat = 50

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(FilmilaColors.accent)
            .frame(maxWidth: .infinity)
            .frame(minHeight: max(44, height))
            .background(FilmilaColors.accentSubtle)
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(FilmilaColors.accent.opacity(0.65), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeInOut(duration: 0.15), value: configuration.isPressed)
    }
}
