import XCTest
@testable import Filmila

final class AuthServiceTests: XCTestCase {
    func testEmailValidationChecksEntireField() {
        XCTAssertTrue("viewer+film@example.com".isValidEmail)
        XCTAssertFalse("prefix viewer@example.com".isValidEmail)
        XCTAssertFalse("viewer@example.com suffix".isValidEmail)
        XCTAssertFalse("viewer.example.com".isValidEmail)
        XCTAssertFalse("".isValidEmail)
    }

    func testFilmLinksAndUnrelatedHosts() {
        XCTAssertEqual(DeepLinkHandler.parseRoute(from: URL(string: "filmila://films/82")!), .filmDetail(filmId: 82))
        XCTAssertEqual(DeepLinkHandler.parseRoute(from: URL(string: "https://www.filmila.com/films/82")!), .filmDetail(filmId: 82))
        XCTAssertNil(DeepLinkHandler.parseRoute(from: URL(string: "https://example.org/films/82")!))
        XCTAssertNil(DeepLinkHandler.parseRoute(from: URL(string: "filmila://films/missing")!))
    }

    func testRestorationRetriesNetworkErrorsButNotRejectedRoles() {
        let offline = URLError(.notConnectedToInternet)
        XCTAssertTrue(isTransientNetworkFailure(offline))
        XCTAssertTrue(isTransientNetworkFailure(NSError(domain: "wrapped", code: 1,
                                                       userInfo: [NSUnderlyingErrorKey: offline])))
        XCTAssertFalse(isTransientNetworkFailure(AuthServiceError.viewerRoleRequired))
        XCTAssertFalse(isTransientNetworkFailure(AuthServiceError.profileNotFound))
    }

    func testLanguageRespectsPreferenceBeforeDeviceRegion() {
        XCTAssertEqual(LanguageBundleOverride.initialCode(stored: nil, preferred: ["ar-SA"]), "ar")
        XCTAssertEqual(LanguageBundleOverride.initialCode(stored: "en", preferred: ["ar-SA"]), "en")
        XCTAssertEqual(LanguageBundleOverride.initialCode(stored: nil, preferred: ["fr", "en-US"]), "en")
    }

    func testLateProfileCannotPublishAfterSignOutOrViewerChange() {
        let a = UUID(), b = UUID()
        XCTAssertTrue(AuthViewerRoleValidator.matchesAccount(candidate: a, profile: a, current: a))
        XCTAssertFalse(AuthViewerRoleValidator.matchesAccount(candidate: a, profile: a, current: nil))
        XCTAssertFalse(AuthViewerRoleValidator.matchesAccount(candidate: a, profile: a, current: b))
        XCTAssertFalse(AuthViewerRoleValidator.matchesAccount(candidate: a, profile: b, current: b))
    }

    func testInvalidRoleThrowsViewerRoleRequired() {
        XCTAssertThrowsError(try AuthViewerRoleValidator.requireAllowedProfileRole("ADMIN")) { error in
            XCTAssertEqual(error as? AuthServiceError, .viewerRoleRequired)
        }
    }

    func testWhitespacePaddedViewerRoleAccepted() throws {
        XCTAssertNoThrow(try AuthViewerRoleValidator.requireAllowedProfileRole("  viewer  "))
    }

    func testFilmmakerRoleAccepted() throws {
        XCTAssertNoThrow(try AuthViewerRoleValidator.requireAllowedProfileRole("FILMMAKER"))
        XCTAssertNoThrow(try AuthViewerRoleValidator.requireAllowedProfileRole("  filmmaker  "))
    }
}

extension AuthServiceTests {
    func testMalformedFilmIDsCannotOpenViewerDetails() {
        for value in ["filmila://films/0", "filmila://films/-1",
                      "https://filmila.com/films/0", "https://www.filmila.com/films/-3"] {
            XCTAssertNil(DeepLinkHandler.parseRoute(from: URL(string: value)!))
        }
        XCTAssertEqual(DeepLinkHandler.parseRoute(from: URL(string: "filmila://payment-complete?filmId=-1")!),
                       .paymentComplete(filmId: nil))
        XCTAssertEqual(DeepLinkHandler.parseRoute(from: URL(string: "filmila://payment-complete?filmId=87")!),
                       .paymentComplete(filmId: 87))
    }
}

extension AuthServiceTests {
    func testAuthCallbackRequiresTrustedOriginAndAuthPayload() {
        XCTAssertTrue(DeepLinkHandler.canConsumeAuthCallback(URL(string: "filmila://auth/callback?code=sample")!))
        XCTAssertTrue(DeepLinkHandler.canConsumeAuthCallback(URL(string: "https://www.filmila.com/auth#access_token=sample")!))
        for raw in ["filmila://films/87", "filmila://auth/callback?code=",
                    "https://example.org/auth?code=sample", "http://filmila.com/auth?code=sample",
                    "https://filmila.com.example.org/auth?code=sample"] {
            XCTAssertFalse(DeepLinkHandler.canConsumeAuthCallback(URL(string: raw)!))
        }
    }
}

extension AuthServiceTests {
    func testAuthenticationFeedbackBelongsToCurrentSessionOnly() {
        let user = UUID(), other = UUID()
        let signedIn = AuthActionFeedback(kind: .signedIn, userID: user)
        XCTAssertTrue(signedIn.matches(currentUserID: user))
        XCTAssertFalse(signedIn.matches(currentUserID: other))
        XCTAssertFalse(signedIn.matches(currentUserID: nil))
        XCTAssertFalse(AuthActionFeedback(kind: .signedIn, userID: nil).matches(currentUserID: nil))
        let signedOut = AuthActionFeedback(kind: .signedOut, userID: nil)
        XCTAssertTrue(signedOut.matches(currentUserID: nil))
        XCTAssertFalse(signedOut.matches(currentUserID: user))
        XCTAssertNotEqual(signedIn.id, signedOut.id)
    }
}

extension AuthServiceTests {
    @MainActor
    func testAuthErrorsNeverExposeRawBackendDetails() {
        let raw = NSError(domain: "server", code: 400,
                          userInfo: [NSLocalizedDescriptionKey: "internal diagnostic payload"])
        XCTAssertEqual(AuthViewModel.userFacingMessage(for: raw),
                       String(localized: "auth_error_request_failed"))
        let credentials = NSError(domain: "auth", code: 400,
                                  userInfo: [NSLocalizedDescriptionKey: "Invalid login credentials"])
        XCTAssertEqual(AuthViewModel.userFacingMessage(for: credentials, signingIn: true),
                       String(localized: "auth_error_invalid_credentials"))
        XCTAssertEqual(AuthViewModel.userFacingMessage(for: credentials),
                       String(localized: "auth_error_request_failed"))
        XCTAssertEqual(AuthViewModel.userFacingMessage(for: URLError(.notConnectedToInternet)),
                       String(localized: "auth_error_connection"))
    }
}

extension AuthServiceTests {
    func testSocialProfileMediaKeyMustMatchCurrentOwnerAndKind() {
        let viewer = UUID(), other = UUID(), image = UUID()
        let key = "social/avatars/\(viewer.uuidString.lowercased())/\(image.uuidString.lowercased()).webp"
        XCTAssertTrue(SocialProfileMedia.isOwnedKey(key, kind: .avatar, viewer: viewer))
        XCTAssertFalse(SocialProfileMedia.isOwnedKey(key, kind: .cover, viewer: viewer))
        XCTAssertFalse(SocialProfileMedia.isOwnedKey(key, kind: .avatar, viewer: other))
        XCTAssertFalse(SocialProfileMedia.isOwnedKey(key + "/extra", kind: .avatar, viewer: viewer))
        XCTAssertFalse(SocialProfileMedia.isOwnedKey(key.replacingOccurrences(of: ".webp", with: ".jpg"), kind: .avatar, viewer: viewer))
        let url = SocialProfileMedia.url(key).flatMap { URLComponents(string: $0) }
        XCTAssertEqual(url?.host, "social.filmila.com")
        XCTAssertEqual(url?.queryItems?.first?.value, key)
        XCTAssertNil(SocialProfileMedia.url(nil))
    }
}

extension AuthServiceTests {
    func testComposerReturnFinishesEditingWithoutChangingDraft() {
        XCTAssertTrue(FilmilaComposerKeyboard.isReturn("مرحبا", "مرحبا\n"))
        XCTAssertTrue(FilmilaComposerKeyboard.isReturn("Hello", "Hello\n"))
        XCTAssertTrue(FilmilaComposerKeyboard.isReturn("", "\n"))
        XCTAssertFalse(FilmilaComposerKeyboard.isReturn("Hello", "Hello\nWorld"))
        XCTAssertFalse(FilmilaComposerKeyboard.isReturn("Hello", "Hello!"))
        XCTAssertFalse(FilmilaComposerKeyboard.isReturn("Hello", ""))
    }
}


extension AuthServiceTests {
    @MainActor
    func testRootTabBarHidesOnlyForDrawerOrRootEditing() {
        XCTAssertTrue(RootTabKeyboardFocusKey.showsBar(drawerOpen: false, editing: false))
        XCTAssertFalse(RootTabKeyboardFocusKey.showsBar(drawerOpen: true, editing: false))
        XCTAssertFalse(RootTabKeyboardFocusKey.showsBar(drawerOpen: false, editing: true))
        XCTAssertFalse(RootTabKeyboardFocusKey.showsBar(drawerOpen: true, editing: true))
        var focused = RootTabKeyboardFocusKey.defaultValue
        RootTabKeyboardFocusKey.reduce(value: &focused, nextValue: { false })
        XCTAssertFalse(focused)
        RootTabKeyboardFocusKey.reduce(value: &focused, nextValue: { true })
        RootTabKeyboardFocusKey.reduce(value: &focused, nextValue: { false })
        XCTAssertTrue(focused)
    }
}

extension AuthServiceTests {
    @MainActor
    func testDrawerLabelsFollowAppLanguageAndSwitchBack() {
        let language = AppLanguageController.shared
        let previousCode = language.code
        let previousPreference = UserDefaults.standard.object(forKey: AppLanguage.storageKey)
        defer {
            language.select(previousCode)
            UserDefaults.standard.set(previousPreference, forKey: AppLanguage.storageKey)
        }

        let labels: [(key: String, ar: String, en: String)] = [
            ("shell_menu_open", "فتح القائمة", "Open menu"),
            ("shell_menu_close", "إغلاق القائمة", "Close menu"),
            ("shell_browse_heading", "تصفح", "Browse"),
            ("shell_browse_films", "أفلام", "Films"),
            ("shell_browse_genres", "الأنواع", "Genres"),
            ("tab_watchlist", "مكتبتي", "My Library"),
            ("tab_community", "المجتمع", "Community"),
            ("tab_profile", "حسابي", "Profile"),
            ("auth_sign_in", "تسجيل الدخول", "Sign In"),
            ("shell_submission_paused_title", "تقديم الأفلام متوقف مؤقتًا", "Film submissions temporarily paused"),
            ("shell_submission_paused_body", "نعمل على تحديث آلية التقديم. سيُفتح التقديم مجددًا عند اكتمالها.", "We are updating the submission process. Submissions will reopen when it is ready."),
            ("splash_tagline", "أفلام قصيرة.. تستاهل وقتك.", "Short films worth your time."),
            ("splash_preparing", "جارٍ تجهيز فلميلا", "Preparing Filmila"),
            ("genres_all_films", "جميع الأفلام", "All films"),
            ("catalog_loading", "جارٍ تحميل الأفلام…", "Loading films…")
        ]

        for code in ["en", "ar", "en"] {
            language.select(code)
            XCTAssertEqual(language.code, code)
            XCTAssertEqual(language.layoutDirection, code == "ar" ? .rightToLeft : .leftToRight)
            for label in labels {
                XCTAssertEqual(language.localized(label.key), code == "ar" ? label.ar : label.en, label.key)
            }
        }
    }
}
