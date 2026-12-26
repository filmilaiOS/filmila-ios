import SwiftUI
import UIKit

struct RootView: View {
    @EnvironmentObject private var auth: AuthService
    @EnvironmentObject private var language: AppLanguageController
    @Environment(\.container) private var container
    @EnvironmentObject private var network: NetworkMonitor
    @Environment(\.scenePhase) private var phase
    @State private var bootstrapTask: Task<Void, Never>?
    @State private var selectedTab = 0

    var body: some View {
        Group {
            if auth.isLoading {
                SplashView()
            } else {
                // Always mount MainTabView so deep links and payment callbacks are consumed
                // even when logged out; auth is presented from the drawer / My List sheets.
                MainTabView(container: container, selectedTab: $selectedTab)
                    .id(language.code)
            }
        }
        .safeAreaInset(edge: .top) {
            if auth.needsRestoreRetry {
                Button(String(localized: "session_retry")) { Task { await auth.restoreSession() } }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(FilmilaColors.surface)
            }
        }
        .overlay(alignment: .top) { AuthActionFeedbackBanner() }
        .task(id: auth.actionFeedback?.id) {
            guard let feedback = auth.actionFeedback else { return }
            if feedback.matches(currentUserID: auth.session?.user.id), UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(notification: .announcement, argument: language.localized(feedback.messageKey))
            }
            do { try await Task.sleep(nanoseconds: 4_500_000_000) } catch { return }
            guard !Task.isCancelled else { return }
            auth.dismissActionFeedback(id: feedback.id)
        }
        .onChange(of: network.isConnected) { connected in
            if connected && auth.needsRestoreRetry { Task { await auth.restoreSession() } }
        }
        .onChange(of: phase) { value in
            if value == .active && auth.needsRestoreRetry { Task { await auth.restoreSession() } }
        }
        .onAppear { startBootstrap() }
        .onChange(of: phase) { value in
            if value == .active && auth.isLoading { startBootstrap() }
        }
    }

    private func startBootstrap() {
        guard auth.isLoading, bootstrapTask == nil else { return }
        // A view-scoped .task can be cancelled during cold-launch scene transitions.
        bootstrapTask = Task { @MainActor in
            await auth.restoreSession()
            bootstrapTask = nil
        }
    }
}

/// Shared across the root and deep-linked film cover so a completed login
/// is visible even when the film destination remains presented.
struct AuthActionFeedbackBanner: View {
    @EnvironmentObject private var auth: AuthService
    @EnvironmentObject private var language: AppLanguageController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let feedback = auth.actionFeedback, feedback.matches(currentUserID: auth.session?.user.id) {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(FilmilaColors.cinemaCyan)
                        .accessibilityHidden(true)
                    Text(language.localized(feedback.messageKey))
                        .font(.filmilaBodyMedium)
                        .foregroundStyle(FilmilaColors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button {
                        auth.dismissActionFeedback(id: feedback.id)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(FilmilaColors.textSecondary)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(language.localized("auth_feedback_dismiss"))
                }
                .padding(.leading, 14)
                .padding(.trailing, 4)
                .padding(.vertical, 5)
                .background(FilmilaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(FilmilaColors.cinemaCyan.opacity(0.38)))
                .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                .frame(maxWidth: 480)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .transition(.opacity)
                .accessibilityIdentifier("auth_action_feedback")
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: auth.actionFeedback?.id)
    }
}

#if DEBUG
#Preview {
    let container = PreviewContainer()
    RootView()
        .environment(\.container, container)
        .environmentObject(PreviewContainer.makeSignedInAuthForPreviews())
        .environmentObject(AppLanguageController.shared)
        .environmentObject(container.pathMonitor)
        .environmentObject(container.deepLinkHandler)
        .preferredColorScheme(.dark)
}
#endif
