import UIKit
import XCTest
import Keystore_iOS
@testable import novawallet

final class SceneDelegateTests: XCTestCase {
    func testReconnectionPreservesTheRootController() throws {
        // given
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let appDelegate = AppDelegate()
        let sceneDelegate = SceneDelegate()
        let window = NovaWindow(windowScene: scene)
        let controller = UIViewController()
        window.rootViewController = controller
        appDelegate.window = window
        sceneDelegate.window = window
        defer { window.isHidden = true }

        // when
        sceneDelegate.sceneDidDisconnect(scene)
        XCTAssertNil(sceneDelegate.window)
        let reconnected = appDelegate.connectWindow(to: scene)

        // then
        XCTAssertTrue(reconnected === window)
        XCTAssertTrue(reconnected.windowScene === scene)
        XCTAssertTrue(reconnected.rootViewController === controller)
    }

    func testColdStartIncludesOnlyDirectAndUniversalLinksOnce() throws {
        let direct = try XCTUnwrap(URL(string: "novawallet://nova/open"))
        let universal = try XCTUnwrap(URL(string: "https://example.com/open"))
        let activity = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
        activity.webpageURL = universal

        let unrelated = NSUserActivity(activityType: "test.unrelated")
        unrelated.webpageURL = URL(string: "https://example.com/ignored")

        let links = SceneDelegate.links(urls: [direct, universal], activities: [activity, unrelated])

        XCTAssertEqual(links, [direct, universal])
        XCTAssertEqual(SceneDelegate.links(urls: [], activities: [activity]), [universal])
    }
}

private final class SceneAuthorizationSpy: SecurityLayerWireframeProtocol {
    var isAuthorizing = false
    var events: [String] = []

    func showSecuringOverlay() {}
    func hideSecuringOverlay() {}

    func showAuthorization() {
        isAuthorizing = true
        events.append("authorization")
    }
}

private final class ScenePushSpy: PushNotificationHandlingServiceProtocol {
    var received: [String] = []

    func handle(userInfo: [AnyHashable: Any], completion: @escaping (Bool) -> Void) {
        if let message = userInfo["message"] as? String {
            received.append(message)
        }
        completion(true)
    }
}

final class SceneActionTests: XCTestCase {
    private let proxy = SecuredApplicationHandlerProxy()
    private let wireframe = SceneAuthorizationSpy()
    private let pushes = ScenePushSpy()
    private let notification = Notification(name: UIApplication.didBecomeActiveNotification)
    private var service: SecurityLayerService!
    private var actions: SceneActionQueue!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let keystore = InMemoryKeychain()
        try keystore.saveKey(Data(), with: KeystoreTag.pincode.rawValue)
        let presenter = SecurityLayerPresenter(wireframe: wireframe)
        let interactor = SecurityLayerInteractor(
            presenter: presenter, applicationHandler: proxy, keystore: keystore, inactivityDelay: -1
        )
        service = SecurityLayerService(interactor: interactor, wireframe: wireframe, applicationHandlingProxy: proxy)
        proxy.securedLayer = service
        interactor.setup()

        actions = SceneActionQueue(securityLayer: service, pushes: pushes) { [wireframe] url in
            wireframe.events.append(url.lastPathComponent)
        }
    }

    private func finishModal(authorized: Bool, isAppLock: Bool = false) {
        wireframe.isAuthorizing = false
        if isAppLock {
            service.executeScheduledRequests(authorized)
        }
        NotificationCenter.default.post(name: .modalAuthorizationDidFinish, object: authorized)
    }

    private func activate() {
        actions.sceneDidBecomeActive()
        proxy.didBecomeActiveHandler(notification: notification)
    }

    private func leaveScene() {
        actions.sceneWillResignActive()
        proxy.willResignActiveHandler(notification: .init(name: UIApplication.willResignActiveNotification))
        actions.sceneDidEnterBackground()
        proxy.didEnterBackgroundHandler(notification: .init(name: UIApplication.didEnterBackgroundNotification))
    }

    private func tap(_ message: String, date: TimeInterval = 1, completion: () -> Void = {}) {
        actions.receiveNotification(
            identifier: message,
            date: Date(timeIntervalSince1970: date),
            userInfo: ["message": message],
            completion: completion
        )
    }

    func testReconnectionWaitsForInactivityCheckAndSuccessfulAuthorization() throws {
        // given
        activate()
        leaveScene()
        actions.sceneDidDisconnect()
        tap("detached")
        actions.open(try XCTUnwrap(URL(string: "https://example.com/reconnected")))
        XCTAssertTrue(wireframe.events.isEmpty)
        XCTAssertTrue(pushes.received.isEmpty)

        // when
        proxy.willEnterForegroundHandler(notification: .init(name: UIApplication.willEnterForegroundNotification))
        activate()
        XCTAssertEqual(wireframe.events, ["authorization"])
        XCTAssertTrue(pushes.received.isEmpty)
        finishModal(authorized: true, isAppLock: true)

        // then
        XCTAssertEqual(wireframe.events, ["authorization", "reconnected"])
        XCTAssertEqual(pushes.received, ["detached"])
    }

    func testGoingBackToBackgroundDuringAuthorizationDiscardsPendingActions() throws {
        activate()
        leaveScene()
        actions.open(try XCTUnwrap(URL(string: "https://example.com/cancelled")))
        tap("cancelled")
        activate()
        XCTAssertTrue(wireframe.isAuthorizing)
        leaveScene()
        activate()
        finishModal(authorized: true, isAppLock: true)

        XCTAssertFalse(wireframe.events.contains("cancelled"))
        XCTAssertTrue(pushes.received.isEmpty)
    }

    func testConnectedSceneAloneCannotReleasePendingActions() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/staking"))
        actions.open(url)
        actions.sceneDidBecomeActive()
        XCTAssertTrue(wireframe.events.isEmpty)
        proxy.didBecomeActiveHandler(notification: notification)
        XCTAssertEqual(wireframe.events, ["staking"])
        actions.open(url)
        XCTAssertEqual(wireframe.events, ["staking", "staking"])
    }

    func testDifferentEarlyTapsAreKeptAndDuplicatesAreAcknowledgedOncePerCallback() {
        var completions = 0
        tap("a") { completions += 1 }
        tap("b") { completions += 1 }
        tap("a")
        XCTAssertEqual(completions, 2)
        XCTAssertTrue(pushes.received.isEmpty)

        activate()
        tap("a") { completions += 1 }
        tap("b") { completions += 1 }
        tap("a", date: 2) { completions += 1 }

        XCTAssertEqual(completions, 5)
        XCTAssertEqual(pushes.received, ["a", "b", "a"])
    }

    func testSceneDeliveryBeforeNotificationDelegateAndWhileDisconnected() {
        tap("first")
        activate()
        var completions = 0
        tap("first") { completions += 1 }
        XCTAssertEqual(completions, 1)
        actions.sceneDidDisconnect()
        tap("second") { completions += 1 }
        XCTAssertEqual(completions, 2)
        XCTAssertEqual(pushes.received, ["first"])
        activate()
        XCTAssertEqual(pushes.received, ["first", "second"])
    }

    func testFreshActionsAfterDismissingFeaturePinDoNotWaitForAnotherActivation() throws {
        wireframe.isAuthorizing = true
        activate()
        tap("during")
        actions.open(try XCTUnwrap(URL(string: "https://example.com/during")))
        XCTAssertTrue(pushes.received.isEmpty)
        XCTAssertTrue(wireframe.events.isEmpty)
        finishModal(authorized: false)
        tap("fresh")
        actions.open(try XCTUnwrap(URL(string: "https://example.com/fresh")))

        XCTAssertEqual(pushes.received, ["fresh"])
        XCTAssertEqual(wireframe.events, ["fresh"])
    }

    func testSuccessfulFeaturePinDeliversWaitingActionsWithoutAnotherActivation() throws {
        activate()
        wireframe.isAuthorizing = true
        tap("during")
        actions.open(try XCTUnwrap(URL(string: "https://example.com/during")))
        XCTAssertTrue(pushes.received.isEmpty)
        XCTAssertTrue(wireframe.events.isEmpty)
        finishModal(authorized: true)
        XCTAssertEqual(pushes.received, ["during"])
        XCTAssertEqual(wireframe.events, ["during"])
        tap("after")
        XCTAssertEqual(pushes.received, ["during", "after"])
    }

    func testCancellingPresentedPinDiscardsQueuedTap() throws {
        // given
        let application = UIApplication.shared
        let scene = try XCTUnwrap(application.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let delegate = try XCTUnwrap(application.delegate as? AppDelegate)
        let previous = delegate.window
        let window = NovaWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        delegate.window = window
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            delegate.window = previous
            previous?.makeKeyAndVisible()
        }

        let presenter = SecurityLayerWireframe()
        let interactor = SecurityLayerInteractor(
            presenter: SecurityLayerPresenter(wireframe: presenter),
            applicationHandler: proxy,
            keystore: InMemoryKeychain(),
            inactivityDelay: 0
        )
        service = SecurityLayerService(interactor: interactor, wireframe: presenter, applicationHandlingProxy: proxy)
        proxy.securedLayer = service
        interactor.setup()
        actions = SceneActionQueue(securityLayer: service, pushes: pushes) { _ in }
        activate()

        // when
        let cancelled = expectation(description: "PIN dismissed")
        presenter.authorizeByPinCode(animated: false, cancellable: true) { authorized in
            XCTAssertFalse(authorized)
            cancelled.fulfill()
        }
        XCTAssertNotNil(window.rootViewController?.presentedViewController)
        tap("during")
        XCTAssertTrue(pushes.received.isEmpty)
        presenter.showAuthorizationCompletion(with: false)
        wait(for: [cancelled], timeout: Constants.defaultExpectationDuration)

        // then
        XCTAssertNil(window.rootViewController?.presentedViewController)
        tap("after")
        XCTAssertEqual(pushes.received, ["after"])
    }

    func testBackgroundingDiscardsPendingTapsAndPreservesOtherServicesWork() {
        activate()
        wireframe.isAuthorizing = true
        var results: [Bool] = []
        service.scheduleExecution { results.append($0) }
        tap("cancelled")
        XCTAssertTrue(pushes.received.isEmpty)
        leaveScene()
        XCTAssertTrue(results.isEmpty)
        activate()
        finishModal(authorized: true, isAppLock: true)
        XCTAssertEqual(results, [true])
        tap("new")
        XCTAssertEqual(pushes.received, ["new"])
    }

    func testDeclinedAuthorizationCannotReplayWhenAnotherLinkArrives() {
        activate()
        wireframe.isAuthorizing = true
        tap("declined")
        finishModal(authorized: false, isAppLock: true)
        tap("after")
        XCTAssertEqual(pushes.received, ["after"])
    }
}
