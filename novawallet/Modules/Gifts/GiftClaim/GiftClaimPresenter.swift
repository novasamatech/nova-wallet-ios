import Foundation
import Foundation_iOS

final class GiftClaimPresenter {
    weak var view: GiftClaimViewProtocol?
    let wireframe: GiftClaimWireframeProtocol
    let interactor: GiftClaimInteractorInputProtocol
    let viewModelFactory: GiftClaimViewModelFactoryProtocol
    let localizationManager: LocalizationManagerProtocol

    private enum Recovery {
        case retrySetup
        case retryClaim(GiftClaimInteractor.ClaimSetupResult)
        case refreshWallet
    }

    private enum State {
        case selectingWallet
        case loading
        case failed(Recovery, alertId: UUID? = UUID())
        case ready(GiftClaimInteractor.ClaimSetupResult)
        case submitting(GiftClaimInteractor.ClaimSetupResult)
        case finished
    }

    private var state: State = .loading
    private var selectedWallet: MetaAccountModel?
    private var displayedChain: ChainModel?

    init(
        interactor: GiftClaimInteractorInputProtocol,
        wireframe: GiftClaimWireframeProtocol,
        viewModelFactory: GiftClaimViewModelFactoryProtocol,
        localizationManager: LocalizationManagerProtocol
    ) {
        self.interactor = interactor
        self.wireframe = wireframe
        self.viewModelFactory = viewModelFactory
        self.localizationManager = localizationManager
    }
}

// MARK: - Private

private extension GiftClaimPresenter {
    func presentFeeError() {
        let localizedStrings = R.string(
            preferredLanguages: localizationManager.selectedLocale.rLanguages
        ).localizable
        state = .finished
        let close = AlertPresentableAction(title: localizedStrings.commonGotIt(), style: .cancel) { [weak self] in
            guard let self else { return }
            wireframe.dismissClaim(from: view)
        }
        let model = AlertPresentableViewModel(
            title: localizedStrings.commonNotEnoughFeeTitle(),
            message: localizedStrings.giftErrorClaimFeeMessage(),
            actions: [close],
            closeAction: nil
        )
        wireframe.showClaimFeeError(model, from: view)
    }

    func refreshClaim() {
        state = .loading
        view?.didStartLoading()
        interactor.changeWallet(to: selectedWallet)
    }
}

// MARK: - GiftClaimPresenterProtocol

extension GiftClaimPresenter: GiftClaimPresenterProtocol {
    func actionClaim() {
        switch state {
        case let .ready(setup), let .failed(.retryClaim(setup), _):
            state = .submitting(setup)
            view?.didStartLoading()
            interactor.claimGift(with: setup.giftDescription)
        case .failed:
            refreshClaim()
        case .selectingWallet, .loading, .submitting, .finished:
            break
        }
    }

    func actionSelectWallet() {
        guard let displayedChain else { return }

        let selectedWalletId: MetaAccountModel.Id
        switch state {
        case let .ready(setup), let .failed(.retryClaim(setup), _):
            selectedWalletId = setup.giftedWallet.wallet.metaId
        case .failed:
            // Wallet IDs are nonempty. Leave every row selectable until a quote succeeds.
            selectedWalletId = ""
        case .selectingWallet, .loading, .submitting, .finished:
            return
        }

        wireframe.showGiftWalletChoose(
            from: view,
            selectedWalletId: selectedWalletId,
            chain: displayedChain,
            delegate: self,
            filter: GiftWalletListFilter()
        )
    }

    func actionManageWallets() {
        wireframe.showManageWallets(from: view)
    }

    func setup() {
        interactor.setup()
    }

    func endUnpacking() {
        wireframe.complete(
            from: view,
            with: R.string(
                preferredLanguages: localizationManager.selectedLocale.rLanguages
            ).localizable.giftClaimSuccessStatus()
        )
    }
}

// MARK: - GiftClaimInteractorOutputProtocol

extension GiftClaimPresenter: GiftClaimInteractorOutputProtocol {
    func didReceive(selectedWallet: MetaAccountModel?) {
        self.selectedWallet = selectedWallet

        switch state {
        case .loading, .ready, .failed(_, nil):
            refreshClaim()
        case let .failed(_, alertId):
            // Wait for dismissal so a new setup error cannot overlap the current alert.
            state = .failed(.refreshWallet, alertId: alertId)
        case .selectingWallet, .submitting, .finished:
            break
        }
    }

    func didClaimSuccessfully() {
        guard case let .submitting(setup) = state else { return }

        state = .finished
        view?.didStopLoading()

        let chainAsset = setup.giftDescription.chainAsset
        if let viewModel = viewModelFactory.createGiftUnpackingViewModel(for: chainAsset) {
            view?.didReceiveUnpacking(viewModel: viewModel)
        }
    }

    func didReceive(_ claimSetupResult: GiftClaimInteractor.ClaimSetupResult) {
        guard case .loading = state else { return }

        guard let viewModel = viewModelFactory.createViewModel(
            from: claimSetupResult.giftDescription,
            giftedWallet: claimSetupResult.giftedWallet,
            locale: localizationManager.selectedLocale
        ) else {
            didReceive(setupError: CommonError.noDataRetrieved)
            return
        }

        selectedWallet = claimSetupResult.giftedWallet.wallet
        displayedChain = claimSetupResult.giftDescription.chainAsset.chain
        state = .ready(claimSetupResult)
        view?.didStopLoading()
        view?.didReceive(viewModel: viewModel)
    }

    func didReceive(setupError: Error) {
        guard case .loading = state else { return }

        state = .failed(.retrySetup)
        presentError(setupError)
    }

    func didReceive(claimError: Error) {
        guard case let .submitting(setup) = state else { return }

        if case EvmGiftSpendError.refreshRequired = claimError {
            refreshClaim()
            return
        }

        state = .failed(selectedWallet == setup.giftedWallet.wallet ? .retryClaim(setup) : .refreshWallet)
        presentError(claimError)
    }
}

private extension GiftClaimPresenter {
    func presentError(_ error: Error) {
        view?.didStopLoading()

        if case EvmGiftSpendError.pending = error {
            let strings = R.string(preferredLanguages: localizationManager.selectedLocale.rLanguages).localizable
            wireframe.showError(
                from: view,
                title: strings.commonTransactionTakingLongerTitle(),
                message: strings.giftErrorTransactionPendingMessage(),
                actionTitle: strings.commonGotIt()
            )
            return
        }

        guard let giftClaimError = error as? GiftClaimError else {
            presentRetryableError()

            return
        }

        switch giftClaimError {
        case .claimingAccountNotFound:
            wireframe.present(
                error: giftClaimError,
                from: view,
                locale: localizationManager.selectedLocale
            )
        case .alreadyClaimed:
            let localizedStrings = R.string(
                preferredLanguages: localizationManager.selectedLocale.rLanguages
            ).localizable

            wireframe.showError(
                from: view,
                title: localizedStrings.giftErrorAlreadyClaimedTitle(),
                message: localizedStrings.giftErrorAlreadyClaimedMessage(),
                actionTitle: localizedStrings.commonGotIt()
            )
        case .feeExceedsGift:
            presentFeeError()
        case let .giftClaimFailed(_, monitorError as EvmTransactionMonitorError) where monitorError.mayStillLand:
            wireframe.present(
                error: monitorError,
                from: view,
                locale: localizationManager.selectedLocale
            )
        default:
            presentRetryableError()
        }
    }

    func presentRetryableError() {
        guard case let .failed(_, alertId?) = state else { return }

        wireframe.showRetryableError(
            from: view,
            locale: localizationManager.selectedLocale,
            retryAction: { [weak self] in
                guard let self, case .failed(_, alertId) = state else { return }

                actionClaim()
            },
            skipAction: { [weak self] in
                guard let self, case let .failed(recovery, currentId) = state, currentId == alertId else { return }

                if case .refreshWallet = recovery {
                    refreshClaim()
                } else {
                    state = .failed(recovery, alertId: nil)
                }
            }
        )
    }
}

// MARK: - WalletsChooseDelegate

extension GiftClaimPresenter: WalletsChooseDelegate {
    func walletChooseDidSelect(item: ManagedMetaAccountModel) {
        switch state {
        case .submitting, .finished, .selectingWallet:
            return
        case .loading, .ready, .failed:
            state = .selectingWallet
            selectedWallet = item.info
        }

        wireframe.closeWalletChoose(on: view) { [weak self] in
            guard let self, case .selectingWallet = state else { return }

            refreshClaim()
        }
    }
}
