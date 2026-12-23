import UIKit
import NovaAnalytics

protocol SwapExecutionFlowHandling: SwapFormReloading {
    var offersReceivedAssetDetails: Bool { get }

    func completeFlow(
        from view: ControllerBackedProtocol?,
        payChainAsset: ChainAsset,
        receiveChainAsset: ChainAsset
    )

    func showReceivedAssetDetails(
        from view: ControllerBackedProtocol?,
        payChainAsset: ChainAsset,
        receiveChainAsset: ChainAsset
    )

    func retryFlow(from view: ControllerBackedProtocol?, initState: SwapSetupInitState)

    func closeFlow(
        from view: ControllerBackedProtocol?,
        payChainAsset: ChainAsset,
        receiveChainAsset: ChainAsset,
        isSwapCompleted: Bool
    )

    func completeDelayedSubmission(
        from reviewView: ControllerBackedProtocol?,
        payChainAsset: ChainAsset,
        receiveChainAsset: ChainAsset,
        presentingSubmission: (ControllerBackedProtocol?) -> Void
    )
}

extension SwapExecutionFlowHandling {
    func flowHost(of executionView: ControllerBackedProtocol?) -> UIViewController? {
        executionView?.controller.presentingViewController
    }
}

final class SwapExecutionPresentedFlowHandler {
    let flowState: SwapTokensFlowStateProtocol
    let completionClosure: SwapCompletionClosure?

    weak var formView: ControllerBackedProtocol?
    private weak var originView: ControllerBackedProtocol?
    private let pushesForm: Bool

    init(
        flowState: SwapTokensFlowStateProtocol,
        completionClosure: SwapCompletionClosure?,
        originView: ControllerBackedProtocol? = nil
    ) {
        self.flowState = flowState
        self.completionClosure = completionClosure
        self.originView = originView
        pushesForm = originView != nil
    }

    func createForm(initState: SwapSetupInitState, source: SwapSource) -> SwapSetupViewProtocol? {
        guard let view = SwapSetupViewFactory.createView(
            state: flowState,
            initState: initState,
            source: source,
            placement: .flow,
            flowHandler: self
        ) else {
            return nil
        }

        if pushesForm {
            view.controller.navigationItem.leftBarButtonItem = UIBarButtonItem(
                image: R.image.iconClose(),
                primaryAction: UIAction { [weak self] _ in
                    self?.popToOrigin(animated: true)
                }
            )
        }

        formView = view

        return view
    }
}

private extension SwapExecutionPresentedFlowHandler {
    var flowPresenter: UIViewController? {
        formView?.controller.presentingViewController
    }

    func replaceForm(_ previousForm: UIViewController?, with newForm: UIViewController) {
        guard
            let navigationController = previousForm?.navigationController,
            let index = navigationController.viewControllers.firstIndex(where: { $0 === previousForm }) else {
            return
        }

        navigationController.viewControllers[index] = newForm
    }

    func popToOrigin(animated: Bool) {
        guard let originController = originView?.controller else {
            return
        }

        originController.navigationController?.popToViewController(originController, animated: animated)
    }

    func dismissFlow(from executionView: ControllerBackedProtocol?, completion: (() -> Void)? = nil) {
        guard pushesForm else {
            flowPresenter?.dismiss(animated: true, completion: completion)
            return
        }

        let host = flowHost(of: executionView)

        popToOrigin(animated: false)

        host?.dismiss(animated: true, completion: completion)
    }
}

extension SwapExecutionPresentedFlowHandler: SwapExecutionFlowHandling {
    var offersReceivedAssetDetails: Bool {
        false
    }

    func completeFlow(
        from view: ControllerBackedProtocol?,
        payChainAsset _: ChainAsset,
        receiveChainAsset: ChainAsset
    ) {
        dismissFlow(from: view) {
            self.completionClosure?(receiveChainAsset)
        }
    }

    func showReceivedAssetDetails(
        from view: ControllerBackedProtocol?,
        payChainAsset: ChainAsset,
        receiveChainAsset: ChainAsset
    ) {
        if completionClosure != nil {
            completeFlow(from: view, payChainAsset: payChainAsset, receiveChainAsset: receiveChainAsset)
            return
        }

        let operationState = AssetOperationState(
            assetListObservable: flowState.assetListObservable,
            swapCompletionClosure: nil
        )

        guard
            let tabs = UIApplication.shared.tabBarController,
            let navigation = tabs.viewControllers?[safe: MainTabBarIndex.wallet] as? UINavigationController,
            let details = AssetDetailsContainerViewFactory.createView(
                chainAsset: receiveChainAsset,
                operationState: operationState
            ) else {
            return
        }

        popToOrigin(animated: false)
        MainTransitionHelper.dismissAllModals(from: view) { _ in
            tabs.selectedIndex = MainTabBarIndex.wallet
            navigation.popToRootViewController(animated: false)
            navigation.pushViewController(details.controller, animated: true)
        }
    }

    func retryFlow(from view: ControllerBackedProtocol?, initState: SwapSetupInitState) {
        guard !pushesForm else {
            let host = flowHost(of: view)
            let previousForm = formView?.controller

            if let retriedForm = createForm(initState: initState, source: .retry) {
                replaceForm(previousForm, with: retriedForm.controller)
                host?.dismiss(animated: true)
            }

            return
        }

        guard let swapView = SwapSetupViewFactory.createView(
            state: flowState,
            initState: initState,
            source: .retry,
            swapCompletionClosure: completionClosure
        ) else {
            return
        }

        let host = flowPresenter

        let navigationController = NovaNavigationController(rootViewController: swapView.controller)

        host?.dismiss(animated: true) {
            host?.presentWithCardLayout(navigationController, animated: true)
        }
    }

    func closeFlow(
        from view: ControllerBackedProtocol?,
        payChainAsset _: ChainAsset,
        receiveChainAsset _: ChainAsset,
        isSwapCompleted _: Bool
    ) {
        dismissFlow(from: view)
    }

    func completeDelayedSubmission(
        from reviewView: ControllerBackedProtocol?,
        payChainAsset _: ChainAsset,
        receiveChainAsset _: ChainAsset,
        presentingSubmission: (ControllerBackedProtocol?) -> Void
    ) {
        guard pushesForm else {
            presentingSubmission(formView)
            return
        }

        popToOrigin(animated: false)

        presentingSubmission(reviewView)
    }

    func reloadForm(with initState: SwapSetupInitState, source: SwapSource) {
        guard
            let previousForm = formView?.controller,
            let reloadedForm = SwapSetupViewFactory.createView(
                state: flowState,
                initState: initState,
                source: source,
                swapCompletionClosure: completionClosure,
                pushedFrom: originView
            ) else {
            return
        }

        if !pushesForm {
            reloadedForm.controller.navigationItem.leftBarButtonItem = previousForm.navigationItem.leftBarButtonItem
        }

        replaceForm(previousForm, with: reloadedForm.controller)
    }
}
