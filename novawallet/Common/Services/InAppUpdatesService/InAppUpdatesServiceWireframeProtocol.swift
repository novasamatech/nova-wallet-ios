import UIKit

protocol InAppUpdatesServiceWireframeProtocol {
    func showUpdates(notInstalledVersions: [Release])
}

final class InAppUpdatesServiceWireframe: InAppUpdatesServiceWireframeProtocol {
    func showUpdates(notInstalledVersions: [Release]) {
        guard
            let window = UIApplication.shared.novaWindow,
            let view = InAppUpdatesViewFactory.createView(versions: notInstalledVersions),
            let topViewController = window.rootViewController?.topModalViewController else {
            return
        }

        let navigationController = NovaNavigationController(rootViewController: view.controller)
        navigationController.barSettings = .defaultSettings.bySettingCloseButton(false)
        topViewController.present(
            navigationController,
            animated: true
        )
    }
}
