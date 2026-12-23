import UIKit
import Foundation_iOS

final class SwapExecutionViewController: UIViewController, ViewHolder {
    typealias RootViewType = SwapExecutionViewLayout

    let presenter: SwapExecutionPresenterProtocol

    init(
        presenter: SwapExecutionPresenterProtocol,
        localizationManager: LocalizationManagerProtocol
    ) {
        self.presenter = presenter
        super.init(nibName: nil, bundle: nil)

        self.localizationManager = localizationManager
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = SwapExecutionViewLayout()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        setupHandlers()
        setupLocalization()

        presenter.setup()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        rootView.statusView.updateAnimationOnAppear()
    }
}

private extension SwapExecutionViewController {
    func setupHandlers() {
        rootView.rateCell.addTarget(self, action: #selector(rateAction), for: .touchUpInside)
        rootView.totalFeeCell.addTarget(self, action: #selector(networkFeeAction), for: .touchUpInside)
        rootView.routeCell.addTarget(self, action: #selector(routeAction), for: .touchUpInside)
        rootView.closeButton.addTarget(self, action: #selector(closeAction), for: .touchUpInside)
        rootView.detailsView.exchangeIdCell.addTarget(self, action: #selector(exchangeIdAction), for: .touchUpInside)
    }

    func setupLocalization() {
        rootView.setup(locale: selectedLocale)
    }

    @objc func rateAction() {
        presenter.showRateInfo()
    }

    @objc func networkFeeAction() {
        presenter.showNetworkFeeInfo()
    }

    @objc func routeAction() {
        presenter.showRouteDetails()
    }

    @objc func closeAction() {
        presenter.activateClose()
    }

    @objc func doneAction() {
        presenter.activateDone()
    }

    @objc func viewReceivedAssetAction() {
        presenter.activateViewReceivedAsset()
    }

    @objc func tryAgainAction() {
        presenter.activateTryAgain()
    }

    @objc func viewTransactionAction() {
        presenter.showFailedTransaction()
    }

    @objc func contactSupportAction() {
        presenter.activateContactSupport()
    }

    @objc func exchangeIdAction() {
        presenter.copyExchangeId()
    }

    func applyExchangeOutcome(_ outcome: SwapExecutionViewModel.ExchangeOutcome) {
        rootView.setFinished(isSuccess: false)

        if outcome.offersSupport {
            let supportButton = rootView.setupSupportButton(for: selectedLocale)
            supportButton.addTarget(self, action: #selector(contactSupportAction), for: .touchUpInside)
        } else {
            let tryAgainButton = rootView.setupTryAgainButton(for: selectedLocale)
            tryAgainButton.addTarget(self, action: #selector(tryAgainAction), for: .touchUpInside)
        }
    }
}

extension SwapExecutionViewController: SwapExecutionViewProtocol {
    func didReceiveExecution(viewModel: SwapExecutionViewModel) {
        rootView.statusView.bind(viewModel: viewModel, locale: selectedLocale)

        switch viewModel {
        case let .completed(completed):
            rootView.setFinished(isSuccess: true)

            let buttons = rootView.setupCompletedButtons(
                for: selectedLocale,
                viewAssetTitle: completed.viewAssetTitle
            )

            buttons.done.addTarget(self, action: #selector(doneAction), for: .touchUpInside)
            buttons.viewAsset?.addTarget(self, action: #selector(viewReceivedAssetAction), for: .touchUpInside)
        case .failed:
            rootView.setFinished(isSuccess: false)

            let tryAgainButton = rootView.setupTryAgainButton(for: selectedLocale)
            tryAgainButton.addTarget(self, action: #selector(tryAgainAction), for: .touchUpInside)
        case .inProgress:
            break
        case .waiting:
            rootView.setRunning()

            let closeButton = rootView.setupWaitingCloseButton(for: selectedLocale)
            closeButton.addTarget(self, action: #selector(closeAction), for: .touchUpInside)
        case let .exchangeOutcome(outcome):
            applyExchangeOutcome(outcome)
        }
    }

    func didUpdateExecution(remainedTime: UInt) {
        rootView.statusView.updateProgress(remainedTime: remainedTime)
    }

    func didReceiveAssetIn(viewModel: SwapAssetAmountViewModel) {
        rootView.pairsView.payCardView.bind(viewModel: viewModel)
    }

    func didReceiveAssetOut(viewModel: SwapAssetAmountViewModel) {
        rootView.pairsView.receiveCardView.bind(viewModel: viewModel)
    }

    func didReceiveRate(viewModel: LoadableViewModelState<String>) {
        rootView.rateCell.bind(loadableViewModel: viewModel)
    }

    func didReceiveRoute(viewModel: LoadableViewModelState<[SwapRouteItemView.ItemViewModel]>) {
        rootView.routeCell.bind(loadableRouteViewModel: viewModel)
    }

    func didReceiveTotalFee(viewModel: LoadableViewModelState<NetworkFeeInfoViewModel>) {
        rootView.totalFeeCell.bind(loadableFeeViewModel: viewModel)
    }

    func didReceiveExchangeId(_ exchangeId: String?) {
        rootView.detailsView.bind(exchangeId: exchangeId)
    }

    func didReceiveSteps(viewModel: SwapExecutionStepsViewModel) {
        rootView.foldedStepsView.isHidden = viewModel.folded == nil

        if let folded = viewModel.folded {
            rootView.foldedStepsView.bind(viewModel: folded.steps, locale: selectedLocale, summary: folded.summary)
        }

        rootView.stepsView.isHidden = viewModel.steps.isEmpty
        rootView.stepsView.bind(viewModel: viewModel.steps, locale: selectedLocale)
        rootView.stepsView.viewTransactionButton?.addTarget(
            self,
            action: #selector(viewTransactionAction),
            for: .touchUpInside
        )
    }
}

extension SwapExecutionViewController: ModalCardPresentationControllerDelegate {
    func presentationControllerShouldDismiss(_: UIPresentationController) -> Bool {
        false
    }
}

extension SwapExecutionViewController: Localizable {
    func applyLocalization() {
        if isViewLoaded {
            setupLocalization()
        }
    }
}
