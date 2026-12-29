import SwiftUI

struct AppShellView<Content: View>: View {
    var showsHeader: Bool = true
    var homeHeaderStyle: Bool = false
    var showsSearchShortcut: Bool = true
    @Binding var isDrawerOpen: Bool
    @ViewBuilder let content: () -> Content

    @Environment(\.shellNavigation) private var shellNavigation
    @State private var ambientTone = FilmilaColors.background

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                VStack(spacing: 0) {
                    if showsHeader {
                        AppHeaderView(homeStyle: homeHeaderStyle, showsSearchShortcut: showsSearchShortcut, ambientTone: ambientTone) {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                isDrawerOpen = true
                            }
                        }
                    }

                    content()
                        .onPreferenceChange(CinematicTonePreference.self) { ambientTone = $0 }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(!isDrawerOpen)
                .accessibilityHidden(isDrawerOpen)

                if isDrawerOpen {
                    Color.black.opacity(0.55)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                isDrawerOpen = false
                            }
                        }
                        .transition(.opacity)

                    HStack(spacing: 0) {
                        MenuDrawerView {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                isDrawerOpen = false
                            }
                        }
                        .frame(width: min(320, geometry.size.width * 0.86))
                        .transition(.move(edge: .leading))

                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }
}

#if DEBUG
#Preview {
    AppShellView(isDrawerOpen: .constant(false)) {
        Text("Content")
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .background(FilmilaColors.background)
    .environmentObject(AuthService())
    .environment(\.shellNavigation, ShellNavigationActions())
    .preferredColorScheme(.dark)
}
#endif
