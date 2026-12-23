import CloudKit
import UIKit
import UserNotifications

struct ReminderNotificationRoute: Equatable, Sendable {
    let deliveryID = UUID()
    let reminderID: UUID
    let petID: UUID
}

@MainActor
enum ReminderNotificationRouter {
    static let didOpenNotification = Notification.Name("ZojiDidOpenReminderNotification")
    private(set) static var pendingRoute: ReminderNotificationRoute?

    static func publish(userInfo: [AnyHashable: Any]) {
        guard let reminderValue = userInfo["reminderID"] as? String,
              let reminderID = UUID(uuidString: reminderValue),
              let petValue = userInfo["petID"] as? String,
              let petID = UUID(uuidString: petValue) else { return }
        let route = ReminderNotificationRoute(reminderID: reminderID, petID: petID)
        pendingRoute = route
        NotificationCenter.default.post(name: didOpenNotification, object: route)
    }

    static func clear(_ route: ReminderNotificationRoute) {
        if pendingRoute == route { pendingRoute = nil }
    }
}

/// Ordinary iPhones stay upright. A foldable opens on a nearly square display
/// that is used both ways round, so it may turn.
enum SupportedOrientations {
    static func mask(forDisplay size: CGSize) -> UIInterfaceOrientationMask {
        let ratio = max(size.width, size.height) / max(1, min(size.width, size.height))
        return ratio < 1.7 ? .allButUpsideDown : .portrait
    }
}

/// Asks the system for time to finish, and says when it runs out.
@MainActor
final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(onExpiration: @escaping @MainActor () async -> Void) {
        id = UIApplication.shared.beginBackgroundTask { [weak self] in
            Task { @MainActor in
                await onExpiration()
                self?.end()
            }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

final class ZojiAppDelegate: NSObject, UIApplicationDelegate, @preconcurrency UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().setNotificationCategories(ReminderNotificationContent.categories)
        return true
    }

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        let size = (window?.windowScene?.screen ?? UIScreen.main).nativeBounds.size
        return SupportedOrientations.mask(forDisplay: size)
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        guard let store = AppServices.store, let familyStore = AppServices.familyStore else {
            ReminderNotificationRouter.publish(userInfo: userInfo)
            return
        }
        let widget = TodayWidgetSync(store: store, familyStore: familyStore)
        var isSettled = false
        let handler = ReminderActionHandler(
            completion: RemoteReminderCompletion(store: store, familyStore: familyStore),
            completeEarlierTicks: { await widget.completePendingChecks() },
            onSettled: { isSettled = true }
        )
        // Asks for the time to finish writing when the app is not on screen.
        let isCompletion = response.actionIdentifier == ReminderNotificationContent.Action.done
        let time = BackgroundTime {
            // Stopped before it was done: say so rather than let it look done.
            if isCompletion, !isSettled { await ReminderActionHandler.postFailure(userInfo: userInfo) }
        }
        let result = await handler.handle(
            action: response.actionIdentifier, userInfo: userInfo,
            category: response.notification.request.content.categoryIdentifier
        )
        if result == .openApp {
            ReminderNotificationRouter.publish(userInfo: userInfo)
        } else {
            await widget.run()
        }
        time.end()
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(
            name: "Default Configuration",
            sessionRole: connectingSceneSession.role
        )
        configuration.delegateClass = ZojiSceneDelegate.self
        return configuration
    }
}

final class ZojiSceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        if let metadata = connectionOptions.cloudKitShareMetadata {
            accept(metadata)
        }
    }

    func windowScene(
        _ windowScene: UIWindowScene,
        userDidAcceptCloudKitShareWith metadata: CKShare.Metadata
    ) {
        accept(metadata)
    }

    private func accept(_ metadata: CKShare.Metadata) {
        Task {
            await MainActor.run {
                FamilyShareAcceptanceState.shared.begin(metadata: metadata)
            }
            do {
                try await FamilySharingService.shared.accept(metadata: metadata)
                await MainActor.run {
                    FamilyShareAcceptanceState.shared.beginLoading()
                    NotificationCenter.default.post(
                        name: FamilySharingService.didAcceptShareNotification,
                        object: nil
                    )
                }
            } catch {
                await MainActor.run {
                    FamilyShareAcceptanceState.shared.fail(error.localizedDescription)
                    NotificationCenter.default.post(
                        name: FamilySharingService.didAcceptShareNotification,
                        object: nil,
                        userInfo: ["error": error]
                    )
                }
            }
        }
    }
}
