import Foundation
import UIKit
import UserNotifications

struct NativePushLink: Sendable {
    enum Kind: String, Sendable {
        case workoutReview = "workout_analysis"
        case restTimer = "rest_timer"
    }

    let id: Int
    let binding: UUID
    let kind: Kind

    nonisolated init?(userInfo: [AnyHashable: Any]) {
        guard let data = userInfo["haearn"] as? [String: Any],
              let id = data["notification_id"] as? Int, id > 0,
              let rawBinding = data["binding"] as? String, let binding = UUID(uuidString: rawBinding),
              let rawKind = data["kind"] as? String, let kind = Kind(rawValue: rawKind) else { return nil }
        self.id = id
        self.binding = binding
        self.kind = kind
    }
}

struct NativePushPreference: Codable, Equatable {
    let accountId: Int
    var enabled: Bool
    var binding: UUID?

    private static let key = "nativePushPreference"

    static func load(from defaults: UserDefaults = .standard) -> Self? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }

    static func save(_ preference: Self?, in defaults: UserDefaults = .standard) {
        defaults.set(preference.flatMap { try? JSONEncoder().encode($0) }, forKey: key)
    }

    func accepts(_ link: NativePushLink, accountId: Int) -> Bool {
        enabled && self.accountId == accountId && binding == link.binding
    }
}

enum NativePushEnvironment: String {
    case development, production

    static var current: Self? {
        #if targetEnvironment(simulator)
        nil
        #else
        Bundle.main.object(forInfoDictionaryKey: "HaearnAPNSEnvironment")
            .flatMap { $0 as? String }
            .flatMap(Self.init(rawValue:))
        #endif
    }
}

@MainActor
final class NativePushDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    private weak var model: HaearnModel?
    private var launchNotification: NativePushLink?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func attach(_ model: HaearnModel) {
        self.model = model
        if let launchNotification {
            self.launchNotification = nil
            Task { await model.receiveNativePush(launchNotification) }
        }
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        Task { await model?.registerNativePushToken(token) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        model?.nativePushRegistrationFailed()
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                              willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        if let link = NativePushLink(userInfo: notification.request.content.userInfo) {
            await refresh(for: link)
        }
        return []
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                              didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let link = NativePushLink(userInfo: response.notification.request.content.userInfo) else { return }
        await open(link)
    }

    private func refresh(for link: NativePushLink) async {
        guard model?.acceptsNativePush(link) == true else { return }
        await model?.loadNotifications(quietly: true)
    }

    private func open(_ link: NativePushLink) async {
        if let model { await model.receiveNativePush(link) } else { launchNotification = link }
    }
}
