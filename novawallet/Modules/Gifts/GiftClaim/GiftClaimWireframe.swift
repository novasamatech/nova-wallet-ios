import Foundation

final class GiftClaimWireframe: GiftClaimWireframeProtocol {
    func showClaimFeeError(_ model: AlertPresentableViewModel, from view: ControllerBackedProtocol?) {
        afterTransition(on: view) { [weak self] view in
            self?.present(viewModel: model, style: .alert, from: view)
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
        retryAction: @escaping () -> Void,
        skipAction: @escaping () -> Void
    ) {
        afterTransition(on: view) { [weak self] view in
            // Manage Wallets can still cover the claim when a wallet update fails.
            guard
                view.controller.presentedViewController == nil,
                view.controller.navigationController?.presentedViewController == nil
            else {
                skipAction()
                return
            }

            self?.presentRequestStatus(
                on: view,
                locale: locale,
                retryAction: retryAction,
                skipAction: skipAction
            )
        }
    }
}

private extension GiftClaimWireframe {
    func afterTransition(
        on view: ControllerBackedProtocol?,
        perform action: @escaping (ControllerBackedProtocol) -> Void
    ) {
        guard let view else { return }

        let transition = view.controller.transitionCoordinator
        if transition?.animate(alongsideTransition: nil, completion: { [weak view] _ in
            guard let view else { return }

            action(view)
        }) != true {
            action(view)
        }
    }
}
