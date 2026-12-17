import Foundation
import Foundation_iOS

final class GiftClaimPresenter {
    weak var view: GiftClaimViewProtocol?
    let wireframe: GiftClaimWireframeProtocol
    let interactor: GiftClaimInteractorInputProtocol
    let viewModelFactory: GiftClaimViewModelFactoryProtocol
    let localizationManager: LocalizationManagerProtocol

    var giftDescription: ClaimableGiftDescription?
    var giftedWallet: GiftedWalletType?
    private var retrySetup: (() -> Void)?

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
        giftDescription = nil
        giftedWallet = nil
        retrySetup = nil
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

    func provideViewModel() {
        guard
            let giftDescription,
            let giftedWallet,
            let viewModel = viewModelFactory.createViewModel(
                from: giftDescription,
                giftedWallet: giftedWallet,
                locale: localizationManager.selectedLocale
            )
        else { return }

        view?.didReceive(viewModel: viewModel)
    }

    func provideUnpackingViewModel() {
        guard
            let chainAsset = giftDescription?.chainAsset,
            let viewModel = viewModelFactory.createGiftUnpackingViewModel(for: chainAsset)
        else { return }

        view?.didReceiveUnpacking(viewModel: viewModel)
    }
}

// MARK: - GiftClaimPresenterProtocol

extension GiftClaimPresenter: GiftClaimPresenterProtocol {
    func actionClaim() {
        guard let giftDescription else { return }

        view?.didStartLoading()
        interactor.claimGift(with: giftDescription)
    }

    func actionSelectWallet() {
        guard let giftedWallet, let giftDescription else { return }

        wireframe.showGiftWalletChoose(
            from: view,
            selectedWalletId: giftedWallet.wallet.metaId,
            chain: giftDescription.chainAsset.chain,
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
    func didInvalidateClaim(retry: @escaping () -> Void) {
        retrySetup = retry
        giftDescription = nil
        giftedWallet = nil
    }

    func didClaimSuccessfully() {
        view?.didStopLoading()
        provideUnpackingViewModel()
    }

    func didReceive(_ claimSetupResult: GiftClaimInteractor.ClaimSetupResult) {
        retrySetup = nil
        view?.didStopLoading()
        giftDescription = claimSetupResult.giftDescription
        giftedWallet = claimSetupResult.giftedWallet

        provideViewModel()
    }

    func didReceive(_ error: any Error) {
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
        wireframe.showRetryableError(
            from: view,
            locale: localizationManager.selectedLocale,
            retryAction: { [weak self] in
                if let retrySetup = self?.retrySetup {
                    retrySetup()
                } else {
                    self?.actionClaim()
                }
            }
        )
    }
}

// MARK: - WalletsChooseDelegate

extension GiftClaimPresenter: WalletsChooseDelegate {
    func walletChooseDidSelect(item: ManagedMetaAccountModel) {
        wireframe.closeWalletChoose(on: view) { [weak self] in
            self?.interactor.changeWallet(to: item.info)
        }
    }
}
