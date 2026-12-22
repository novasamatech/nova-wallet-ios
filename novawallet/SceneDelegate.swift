import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var actions: SceneActionQueue?

    func scene(
        _ scene: UIScene,
        willConnectTo _: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard
            !EnviromentVariables.isUnitTesting,
            let windowScene = scene as? UIWindowScene,
            let appDelegate = UIApplication.shared.delegate as? AppDelegate else {
            return
        }

        window = appDelegate.connectWindow(to: windowScene)
        actions = appDelegate.sceneActions
        if let response = connectionOptions.notificationResponse {
            actions?.receive(response)
        }

        openLinks(urls: connectionOptions.urlContexts.map(\.url), activities: connectionOptions.userActivities)
    }

    func sceneDidBecomeActive(_: UIScene) {
        actions?.sceneDidBecomeActive()
    }

    func sceneWillResignActive(_: UIScene) {
        actions?.sceneWillResignActive()
    }

    func sceneDidEnterBackground(_: UIScene) {
        actions?.sceneDidEnterBackground()
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        if window?.windowScene === scene {
            actions?.sceneDidDisconnect()
            window?.windowScene = nil
        }
        actions = nil
        window = nil
    }

    func scene(_: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        openLinks(urls: contexts.map(\.url), activities: [])
    }

    func scene(_: UIScene, continue userActivity: NSUserActivity) {
        openLinks(urls: [], activities: [userActivity])
    }

    @available(iOS 27.0, *)
    @objc(supportedInterfaceOrientationsForWindowScene:)
    func supportedInterfaceOrientations(for _: UIWindowScene) -> UIInterfaceOrientationMask {
        DeviceOrientationManager.shared.enabledOrientations
    }

    static func links(urls: [URL], activities: Set<NSUserActivity>) -> Set<URL> {
        let universalLinks = activities.compactMap { activity in
            activity.activityType == NSUserActivityTypeBrowsingWeb ? activity.webpageURL : nil
        }

        return Set(urls).union(universalLinks)
    }
}

private extension SceneDelegate {
    func openLinks(urls: [URL], activities: Set<NSUserActivity>) {
        for url in Self.links(urls: urls, activities: activities) {
            actions?.open(url)
        }
    }
}

// The app retains the queue across scene disconnections, just like its single wallet window.
final class SceneActionQueue {
    private struct NotificationID: Hashable {
        let identifier: String
        let date: Date
    }

    private let authorization: AuthorizationAccessible
    private let pushes: PushNotificationHandlingServiceProtocol
    private let openURL: (URL) -> Void
    private var isSceneActive = false
    private var hasCheckedInactivity = false
    private var pending: [() -> Void] = []
    private var received: Set<NotificationID> = []

    init(
        securityLayer: SecurityLayerService,
        pushes: PushNotificationHandlingServiceProtocol,
        openURL: @escaping (URL) -> Void
    ) {
        authorization = securityLayer.wireframe
        self.pushes = pushes
        self.openURL = openURL
        securityLayer.applicationHandlingProxy.onInactivityChecked = { [weak self] in
            self?.hasCheckedInactivity = true
            self?.drain()
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(modalAuthorizationDidFinish(_:)),
            name: .modalAuthorizationDidFinish,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // Both the app lock and feature PINs dismiss through AuthorizationPresentable.
    @objc private func modalAuthorizationDidFinish(_ notification: Notification) {
        if notification.object as? Bool == true {
            drain()
        } else {
            pending.removeAll()
        }
    }

    func sceneDidBecomeActive() {
        isSceneActive = true
        drain()
    }

    func sceneWillResignActive() {
        isSceneActive = false
        hasCheckedInactivity = false
    }

    func sceneDidEnterBackground() {
        // Cancel only scene navigation. Other services own their own pending work.
        sceneWillResignActive()
        pending.removeAll()
        received.removeAll()
    }

    func sceneDidDisconnect() {
        sceneWillResignActive()
    }

    func open(_ url: URL) {
        enqueue { [openURL] in openURL(url) }
    }

    func receive(_ response: UNNotificationResponse, completion: () -> Void = {}) {
        let notification = response.notification
        receiveNotification(
            identifier: notification.request.identifier,
            date: notification.date,
            userInfo: notification.request.content.userInfo,
            completion: completion
        )
    }

    func receiveNotification(
        identifier: String,
        date: Date,
        userInfo: [AnyHashable: Any],
        completion: () -> Void
    ) {
        // Acknowledge every system callback even if its other delivery already queued the tap.
        defer { completion() }
        let id = NotificationID(identifier: identifier, date: date)
        guard received.insert(id).inserted else { return }

        enqueue { [pushes] in pushes.handle(userInfo: userInfo) { _ in } }
    }

    private func enqueue(_ action: @escaping () -> Void) {
        pending.append(action)
        drain()
    }

    private func drain() {
        while isSceneActive, hasCheckedInactivity, !authorization.isAuthorizing, !pending.isEmpty {
            let action = pending.removeFirst()
            action()
        }
    }
}
