import UIKit
import Keystore_iOS

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
    // Keep the single wallet session alive if UIKit disconnects and later reconnects its scene.
    var window: UIWindow?

    private(set) lazy var sceneActions = SceneActionQueue(
        securityLayer: SecurityLayerService.shared,
        pushes: PushNotificationHandlingService.shared
    ) { [weak self] url in
        _ = self?.urlHandlingFacade.handle(url: url)
    }

    var settings: SettingsManagerProtocol { SettingsManager.shared }

    var urlHandlingFacade: URLHandlingServiceFacadeProtocol { URLHandlingServiceFacade.shared }

    func application(
        _: UIApplication,
        didFinishLaunchingWithOptions _: AppLaunchOptions?
    ) -> Bool {
        guard !EnviromentVariables.isUnitTesting else { return true }

        setupPushNotificationsDelegate()

        return true
    }

    func connectWindow(to scene: UIWindowScene) -> UIWindow {
        if let window {
            window.windowScene = scene
            window.makeKeyAndVisible()
            return window
        }

        let rootWindow = NovaWindow(windowScene: scene)
        window = rootWindow
        let presenter = RootPresenterFactory.createPresenter(with: rootWindow)
        presenter.loadOnLaunch()

        rootWindow.makeKeyAndVisible()

        // Root installs the URL handlers before Branch reads the first-launch flag.
        setupUrlHandling()

        markAppFirstTimeLaunchIfNeeded()

        return rootWindow
    }

    func setupPushNotificationsDelegate() {
        let notificationCenter = UNUserNotificationCenter.current()
        notificationCenter.delegate = self
    }

    func setupUrlHandling() {
        urlHandlingFacade.configure()
    }

    func markAppFirstTimeLaunchIfNeeded() {
        guard settings.isAppFirstLaunch else { return }

        settings.isAppFirstLaunch = false
    }

    func application(_: UIApplication, supportedInterfaceOrientationsFor _: UIWindow?) -> UIInterfaceOrientationMask {
        DeviceOrientationManager.shared.enabledOrientations
    }

    func application(_: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Logger.shared.debug("Did receive APNS push token")

        PushNotificationsServiceFacade.shared.updateAPNS(token: deviceToken)
    }

    func application(_: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Logger.shared.error("Failed to register push notifications: \(error)")
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _: UNUserNotificationCenter,
        willPresent _: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .badge, .sound])
    }

    func userNotificationCenter(
        _: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        DispatchQueue.main.async {
            self.sceneActions.receive(response, completion: completionHandler)
        }
    }
}

typealias AppLaunchOptions = [UIApplication.LaunchOptionsKey: Any]
