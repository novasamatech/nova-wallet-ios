import Foundation

final class GiftClaimWireframe: GiftClaimWireframeProtocol {
    func showClaimFeeError(_ model: AlertPresentableViewModel, from view: ControllerBackedProtocol?) {
        guard let view else { return }

        let show = { [weak self, weak view] in
            guard let view else { return }

            self?.present(viewModel: model, style: .alert, from: view)
        }

        let transition = view.controller.transitionCoordinator
        if transition?.animate(alongsideTransition: nil, completion: { _ in show() }) != true {
            show()
        }
    }

    func dismissClaim(from view: ControllerBackedProtocol?) {
        view?.controller.navigationController?.presentingViewController?.dismiss(animated: true)
    }

    func showManageWallets(from view: (any ControllerBackedProtocol)?) {
        guard let manageWalletsView = WalletManageViewFactory.createViewForAdding() else {
            return
        }

        let navigationController = NovaNavigationController(
            rootViewController: manageWalletsView.controller
        )

        view?.controller.presentWithCardLayout(
            navigationController,
            animated: true
        )
    }

    func complete(
        from view: ControllerBackedProtocol?,
        with successText: String
    ) {
        let presenter = view?.controller.navigationController?.presentingViewController

        view?.controller.dismiss(animated: true) { [weak self] in
            self?.presentMultilineSuccessNotification(
                successText,
                from: presenter as? ControllerBackedProtocol
            )
        }
    }

    func showError(
        from view: ControllerBackedProtocol?,
        title: String,
        message: String,
        actionTitle: String
    ) {
        present(
            message: message,
            title: title,
            closeAction: actionTitle,
            from: view
        )
    }

    func showRetryableError(
        from view: ControllerBackedProtocol?,
        locale: Locale,
        retryAction: @escaping () -> Void
    ) {
        presentRequestStatus(
            on: view,
            locale: locale,
            retryAction: retryAction
        )
    }
}
