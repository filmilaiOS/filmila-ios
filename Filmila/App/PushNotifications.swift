import OSLog
import Security
import Supabase
import SwiftUI
import UIKit
import UserNotifications

private extension Data {
    var pushHex: String { map { String(format: "%02x", $0) }.joined() }
}

private let pushLog = Logger(subsystem: "com.filmila.app", category: "FilmilaPush")

private enum PushFailure: Error { case storage, signing, registration, session }

enum PushRouting {
    static func filmID(_ payload: [AnyHashable: Any]) -> Int? {
        guard let value = payload["film_id"] as? String,
              let id = Int(value), id > 0 else { return nil }
        return id
    }

    // Development and ad-hoc builds carry the signing profile. Store and
    // TestFlight distributions may be re-signed without an embedded profile.
    static func environment() throws -> String {
        let receipt = Bundle.main.appStoreReceiptURL
        return try environment(profile: Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
                               hasReceipt: receipt.map { FileManager.default.fileExists(atPath: $0.path) } ?? false)
    }

    static func environment(profile: URL?, hasReceipt: Bool) throws -> String {
        if let url = profile {
            let bytes = try Data(contentsOf: url)
            guard let start = bytes.range(of: Data("<?xml".utf8)),
                  let end = bytes.range(of: Data("</plist>".utf8), in: start.lowerBound..<bytes.endIndex),
                  let profile = try PropertyListSerialization.propertyList(
                    from: bytes.subdata(in: start.lowerBound..<end.upperBound), format: nil
                  ) as? [String: Any],
                  let rights = profile["Entitlements"] as? [String: Any],
                  rights["com.apple.developer.team-identifier"] as? String == "ZD8RM2PXDL",
                  let identifier = rights["application-identifier"] as? String,
                  identifier.split(separator: ".", maxSplits: 1).last == "com.filmila.app",
                  let aps = rights["aps-environment"] as? String,
                  ["development", "production"].contains(aps) else { throw PushFailure.signing }
            return aps == "development" ? "sandbox" : "production"
        }
        // App Store and TestFlight builds can lack a receipt before first launch.
        // A profile-less distribution uses production APNs.
        return "production"
    }
}

private struct PushIdentity: Codable {
    let id: UUID
    let secret: String

    static func load(environment: String) throws -> Self {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.filmila.app.apns",
            kSecAttrAccount as String: environment
        ]
        var lookup = query
        lookup[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data {
            return try JSONDecoder().decode(Self.self, from: data)
        }
        guard status == errSecItemNotFound else { throw PushFailure.storage }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, 32, &bytes) == errSecSuccess else { throw PushFailure.storage }
        let identity = Self(id: UUID(), secret: Data(bytes).pushHex)
        var insert = query
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        insert[kSecValueData as String] = try JSONEncoder().encode(identity)
        guard SecItemAdd(insert as CFDictionary, nil) == errSecSuccess else { throw PushFailure.storage }
        return identity
    }
}

private final class PushTransport: NSObject, URLSessionTaskDelegate {
    // Never forward a credential-bearing registration to a redirect target.
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
final class PushNotifications: ObservableObject {
    static let shared = PushNotifications()
    @Published private(set) var permission = UNAuthorizationStatus.notDetermined
    @Published private(set) var consent = UserDefaults.standard.bool(forKey: "push.marketing.v1")
    @Published private(set) var installation: String?
    @Published private(set) var failed = false
    @Published private(set) var synced = false

    private let center = UNUserNotificationCenter.current()
    private let client = URLSession(configuration: .ephemeral, delegate: PushTransport(), delegateQueue: nil)
    private var token: String?
    private var active = false
    private var pending = false
    private var wantsRegistration = false
    private var registering = false
    private var registrationGeneration = 0
    private var registrationFailed = false

    func setConsent(_ enabled: Bool) {
        consent = enabled
        UserDefaults.standard.set(enabled, forKey: "push.marketing.v1")
        if enabled {
            Task {
                let status = await center.notificationSettings().authorizationStatus
                if consent && status == .notDetermined {
                    await authorize()
                } else {
                    refresh()
                }
            }
        } else {
            refresh()
        }
    }

    func authorize() async {
        do {
            pushLog.notice("requesting system notification permission")
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            pushLog.notice("system permission granted=\(granted)")
            refresh()
        } catch {
            let e = error as NSError
            pushLog.notice("permission request failed: domain=\(e.domain) code=\(e.code)")
            failed = true
        }
    }

    func registered(_ data: Data) {
        pushLog.notice("APNs registration succeeded")
        registering = false
        registrationFailed = false
        let value = data.pushHex
        guard token != value || failed || !synced else { return }
        token = value
        refresh(register: false)
    }

    func registrationError(_ error: Error? = nil) {
        if let error {
            let e = error as NSError
            pushLog.notice("APNs registration failed: domain=\(e.domain) code=\(e.code)")
        } else { pushLog.notice("APNs registration failed") }
        registering = false
        registrationFailed = true
        failed = true
    }

    // Serialize writes so an old account or consent value cannot finish last.
    func refresh(register: Bool = true) {
        pending = true
        if register { wantsRegistration = true }
        guard !active else { return }
        active = true
        Task {
            defer { active = false }
            while pending {
                pending = false
                synced = false
                permission = await center.notificationSettings().authorizationStatus
                pushLog.notice("permission=\(self.permission.rawValue) consent=\(self.consent)")
                let allowed = [.authorized, .provisional, .ephemeral].contains(permission)
                if !allowed { registrationFailed = false }
                if wantsRegistration && allowed && !registering {
                    registering = true
                    registrationGeneration += 1
                    let generation = registrationGeneration
                    Task { [weak owner = self] in
                        try? await Task.sleep(nanoseconds: 15_000_000_000)
                        guard let self = owner, self.registering, self.registrationGeneration == generation else { return }
                        self.registrationError()
                    }
                    pushLog.notice("requesting APNs registration")
                    UIApplication.shared.registerForRemoteNotifications()
                }
                wantsRegistration = false
                guard let auth = LiveAppContainer.shared?.sharedAuthService, !auth.isLoading else { pushLog.notice("waiting for auth bootstrap"); continue }
                guard permission != .notDetermined || UserDefaults.standard.bool(forKey: "push.attempted") else { continue }
                var stage = "environment"
                do {
                    let environment = try PushRouting.environment()
                    pushLog.notice("environment=\(environment)")
                    stage = "identity"
                    let identity = try PushIdentity.load(environment: environment)
                    pushLog.notice("identity ready")
                    installation = environment == "sandbox" ? identity.id.uuidString : nil
                    guard token != nil || UserDefaults.standard.bool(forKey: "push.attempted") else { pushLog.notice("waiting for APNs token"); continue }
                    stage = "session"
                    var request = URLRequest(url: URL(string: "https://www.filmila.com/api/push-register")!)
                    request.timeoutInterval = 12
                    request.httpMethod = "POST"
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    if let user = auth.session?.user.id {
                        let session = try await SupabaseManager.shared.client.auth.session
                        guard session.user.id == user else { throw PushFailure.session }
                        request.setValue("Bearer " + session.accessToken, forHTTPHeaderField: "Authorization")
                    } else if auth.needsRestoreRetry && consent && allowed {
                        throw PushFailure.session
                    }
                    if pending { continue }
                    var fields: [String: Any] = [
                        "id": identity.id.uuidString, "secret": identity.secret,
                        "environment": environment, "permission": allowed, "consent": consent,
                        "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
                    ]
                    fields["token"] = token
                    request.httpBody = try JSONSerialization.data(withJSONObject: fields)
                    UserDefaults.standard.set(true, forKey: "push.attempted")
                    stage = "http"
                    pushLog.notice("POST push-register tokenPresent=\(self.token != nil)")
                    let (_, response) = try await client.data(for: request)
                    pushLog.notice("HTTP status=\((response as? HTTPURLResponse)?.statusCode ?? -1)")
                    guard (response as? HTTPURLResponse)?.statusCode == 204 else { throw PushFailure.registration }
                    synced = token != nil || !allowed
                    failed = registrationFailed
                } catch {
                    let e = error as NSError
                    pushLog.notice("failed stage=\(stage) domain=\(e.domain) code=\(e.code)")
                    failed = true
                }
            }
        }
    }

}

struct PushPreferences: View {
    @ObservedObject private var push = PushNotifications.shared
    @Environment(\.openURL) private var openURL
    @Environment(\.locale) private var locale
    private var ar: Bool { locale.language.languageCode?.identifier == "ar" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "bell.badge")
                    .font(.system(size: 22, weight: .semibold))
                    .frame(width: 48, height: 48)
                    .foregroundStyle(FilmilaColors.accent)
                    .background(FilmilaColors.cinemaBlue.opacity(0.23), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(FilmilaColors.cinemaBlue.opacity(0.30)))
                VStack(alignment: .leading, spacing: 4) {
                    Text(ar ? "الإشعارات" : "Notifications").font(.headline)
                    Text(ar ? "خلك قريب من السينما" : "Stay close to cinema")
                        .font(.footnote).foregroundStyle(FilmilaColors.textSecondary)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Toggle(ar ? "الأفلام الجديدة والعروض" : "New films and offers",
                       isOn: Binding(get: { push.consent }, set: { push.setConsent($0) }))
                    .tint(FilmilaColors.primaryActionFill)
                    .frame(minHeight: 44)
                Text(ar ? "أوافق على تلقي إشعارات الأفلام الجديدة والعروض التسويقية. يمكنك إيقافها في أي وقت." : "I agree to receive new film alerts and marketing offers. You can opt out at any time.")
                    .font(.footnote)
                    .foregroundStyle(FilmilaColors.textSecondary)
                Divider()
                if push.permission == .notDetermined {
                    Button(ar ? "السماح بالإشعارات" : "Allow notifications") { Task { await push.authorize() } }
                        .frame(minHeight: 44)
                } else {
                    Button {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    } label: {
                        HStack {
                            Text(push.permission == .denied
                                 ? (ar ? "الإشعارات متوقفة في إعدادات الجهاز" : "Notifications disabled in Settings")
                                 : (ar ? "إعدادات إشعارات الجهاز" : "System notification settings"))
                            Spacer()
                            Image(systemName: "chevron.forward")
                                .font(.caption)
                                .foregroundStyle(FilmilaColors.textSecondary)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if push.synced && push.consent && [.authorized, .provisional, .ephemeral].contains(push.permission) {
                    Label(ar ? "الإشعارات مفعّلة" : "Notifications enabled", systemImage: "checkmark.circle")
                        .font(.footnote).foregroundStyle(.green)
                }
                if push.failed {
                    Button(ar ? "تعذر حفظ الإعدادات، أعد المحاولة" : "Could not save settings. Retry") { push.refresh() }
                        .font(.footnote)
                        .frame(minHeight: 44)
                }
            }
            .padding(16)
            .background(FilmilaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(FilmilaColors.cardBorder))
#if DEBUG
            if let installation = push.installation {
                DisclosureGroup(ar ? "معلومات المطور" : "Developer information") {
                    Button(ar ? "نسخ معرّف التثبيت" : "Copy installation ID") {
                        UIPasteboard.general.string = installation
                    }
                    .frame(minHeight: 44)
                }
                .font(.caption)
                .foregroundStyle(FilmilaColors.textSecondary)
            }
#endif
        }
        .foregroundStyle(FilmilaColors.textPrimary)
        .padding(.horizontal)
        .onAppear { push.refresh() }
    }
}
