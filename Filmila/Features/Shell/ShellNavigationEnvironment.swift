import SwiftUI

enum AuthSheetDestination: Identifiable, Equatable {
    case login
    case register

    var id: String {
        switch self {
        case .login: return "login"
        case .register: return "register"
        }
    }
}

enum BrowseMenuDestination: Equatable {
    case films
    case collections
    case genres
    case moods
    case themes
    case myList
    case community
    case submitFilm
    case about
    case partners
    case help
    case profile
}

struct ShellNavigationActions {
    var openDrawer: () -> Void = {}
    var closeDrawer: () -> Void = {}
    var presentLogin: () -> Void = {}
    var presentFilmLogin: (Int) -> Void = { _ in }
    var filmVisibility: (Int, Bool) -> Void = { _, _ in }
    var presentRegister: () -> Void = {}
    var navigateBrowse: (BrowseMenuDestination) -> Void = { _ in }
}

private struct ShellNavigationActionsKey: EnvironmentKey {
    static let defaultValue = ShellNavigationActions()
}

extension EnvironmentValues {
    var shellNavigation: ShellNavigationActions {
        get { self[ShellNavigationActionsKey.self] }
        set { self[ShellNavigationActionsKey.self] = newValue }
    }
}

/// The login sheet can outlive the navigation link that opened the film.
struct FilmLoginDestination {
    private var pending: Int?

    mutating func begin(_ filmID: Int) { pending = filmID }

    mutating func finish(signedIn: Bool, visible: Int?, hasOtherDestination: Bool) -> Int? {
        defer { pending = nil }
        guard signedIn, !hasOtherDestination, let pending, pending != visible else { return nil }
        return pending
    }
}
