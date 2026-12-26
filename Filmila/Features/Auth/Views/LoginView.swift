import SwiftUI

struct LoginView: View {
    @StateObject private var viewModel: AuthViewModel

    init(authService: AuthServiceProtocol) {
        _viewModel = StateObject(wrappedValue: AuthViewModel(authService: authService))
    }

    var body: some View {
        ZStack {
            AuthScreenChrome(
                title: String(localized: "auth_sign_in"),
                subtitle: String(localized: "auth_sign_in_subtitle")
            ) {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    AuthFormField(title: String(localized: "auth_email")) {
                        TextField(String(localized: "auth_email"), text: $viewModel.email)
                            .textContentType(.username)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.next)
                            .foregroundStyle(FilmilaColors.textPrimary)
                            .disabled(viewModel.isLoading)
                    }

                    AuthFormField(title: String(localized: "auth_password")) {
                        SecureField(String(localized: "auth_password"), text: $viewModel.password)
                            .textContentType(.password)
                            .submitLabel(.go)
                            .foregroundStyle(FilmilaColors.textPrimary)
                            .onSubmit {
                                Task { await viewModel.login() }
                            }
                            .disabled(viewModel.isLoading)
                    }

                    if let error = viewModel.errorMessage {
                        Text(error)
                            .font(.filmilaCaption)
                            .foregroundStyle(FilmilaColors.destructive)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Button {
                        Task { await viewModel.login() }
                    } label: {
                        HStack(spacing: 8) {
                            if viewModel.isLoading { ProgressView().tint(FilmilaColors.primaryActionForeground) }
                            Text(viewModel.isLoading ? String(localized: "auth_signing_in") : String(localized: "auth_sign_in"))
                                .font(.filmilaBodyMedium)
                        }
                    }
                    .buttonStyle(FilmilaPrimaryButtonStyle())
                    .disabled(viewModel.isLoading)
                    .padding(.top, Spacing.sm)

                    NavigationLink {
                        ForgotPasswordView()
                    } label: {
                        Text(String(localized: "auth_forgot_password"))
                            .font(.filmilaCaptionMd)
                            .foregroundStyle(FilmilaColors.accent)
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(viewModel.isLoading)
                }
            }
        }
        .onChange(of: viewModel.email) { _ in viewModel.errorMessage = nil }
        .onChange(of: viewModel.password) { _ in viewModel.errorMessage = nil }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}

#if DEBUG
#Preview {
    NavigationStack {
        LoginView(authService: PreviewContainer().authService)
    }
    .environment(\.container, PreviewContainer())
    .preferredColorScheme(.dark)
}
#endif
