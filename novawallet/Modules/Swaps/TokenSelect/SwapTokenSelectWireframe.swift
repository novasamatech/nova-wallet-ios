import UIKit
import UIKit_iOS
import Foundation_iOS

final class SwapTokenSelectWireframe: SwapTokenSelectWireframeProtocol {
    private weak var networksView: SwapTokenSelectNetworksViewProtocol?
    private weak var routesRetry: UIAlertController?

    func close(view: SwapTokenSelectViewProtocol?) {
        let isCoveredByAddAccountFlow = view?.controller.view.window == nil
        view?.controller.dismiss(animated: !isCoveredByAddAccountFlow)
    }

    func showNetworkSelection(
        from view: SwapTokenSelectViewProtocol?,
        viewModels: [SwapTokenSelectNetworkViewModel],
        completion: @escaping ([ChainModel.Id]) -> Void
    ) {
        guard let networksView = SwapTokenSelectNetworksViewFactory.createView(
            viewModels: viewModels,
            completion: completion
        ) else {
            return
        }

        self.networksView = networksView

        view?.controller.present(networksView.controller, animated: true)
    }

    func presentRoutesRetry(
        on view: SwapTokenSelectViewProtocol?,
        locale: Locale,
        retryAction: @escaping () -> Void,
        skipAction: @escaping () -> Void
    ) -> Bool {
        let presentingView: ControllerBackedProtocol? = networksView ?? view

        guard
            let controller = presentingView?.controller,
            controller.viewIfLoaded?.window != nil,
            controller.presentedViewController == nil,
            !controller.isBeingDismissed,
            !controller.isBeingPresented else { return false }

        presentRequestStatus(
            on: presentingView,
            locale: locale,
            retryAction: retryAction,
            skipAction: skipAction
        )

        routesRetry = controller.presentedViewController as? UIAlertController
        return routesRetry != nil
    }

    func dismissRoutesRetry(completion: @escaping () -> Void) {
        guard let alert = routesRetry else { return }

        let dismissIfReady = { [weak self, weak alert] in
            guard let self, routesRetry === alert else { return true }

            if let alert, alert.presentingViewController?.presentedViewController === alert {
                guard
                    alert.presentedViewController == nil, alert.transitionCoordinator == nil,
                    !alert.isBeingPresented, !alert.isBeingDismissed else { return false }

                routesRetry = nil
                alert.dismiss(animated: true, completion: completion)
            } else {
                completion()
            }

            return true
        }

        guard !dismissIfReady() else { return }

        Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { timer in
            if dismissIfReady() {
                timer.invalidate()
            }
        }
    }

    func showNotAvailable(from view: SwapTokenSelectViewProtocol?, viewModel: TitleDetailsSheetViewModel) {
        let sheetView = TitleDetailsSheetViewFactory.createContentSizedView(from: viewModel)

        if let titleDetailsView = sheetView as? TitleDetailsSheetViewController {
            let locale = LocalizationManager.shared.selectedLocale
            let rootView = titleDetailsView.rootView

            rootView.apply(style: TitleDetailsSheetViewLayout.Style(
                title: .bottomSheetTitle,
                detailsLineHeight: 20,
                spacing: 12,
                actionsBottomInset: 0,
                topInset: 7
            ))
            rootView.detailsLabel.apply(style: .regularSubhedlineSecondary)
            rootView.titleLabel.textAlignment = .center
            rootView.detailsLabel.textAlignment = .center
            rootView.bind(details: viewModel.message.value(for: locale))

            titleDetailsView.preferredContentSize.height = rootView.contentHeight(
                model: viewModel,
                locale: locale
            ) + 16
        }

        sheetView.controller.modalTransitioningFactory = ModalSheetPresentationFactory(configuration: .novaManual)
        sheetView.controller.modalPresentationStyle = .custom

        view?.controller.present(sheetView.controller, animated: true)
    }

    func showAddAccountUnavailable(
        from view: SwapTokenSelectViewProtocol?,
        viewModel: MessageSheetViewModel<UIImage, MessageSheetNoContentViewModel>
    ) {
        guard
            let view,
            let sheetView = MessageSheetViewFactory.createNoContentView(viewModel: viewModel, allowsSwipeDown: true)
        else {
            return
        }

        transitToMessageSheet(sheetView, on: view)
    }
}
