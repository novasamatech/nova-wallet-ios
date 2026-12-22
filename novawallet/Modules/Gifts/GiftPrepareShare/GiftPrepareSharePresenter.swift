import Foundation
import BigInt
import Foundation_iOS

final class GiftPrepareSharePresenter {
    weak var view: GiftPrepareShareViewProtocol?
    let wireframe: GiftPrepareShareWireframeProtocol
    let interactor: GiftPrepareShareInteractorInputProtocol
    let viewModelFactory: GiftPrepareShareViewModelFactoryProtocol

    let localizationManager: LocalizationManagerProtocol

    var chainAsset: ChainAsset?
    var gift: GiftModel?
    var viewModel: GiftPrepareViewModel?

    private var isBusy = false
    var flowStyle: GiftPrepareShareViewStyle

    init(
        interactor: GiftPrepareShareInteractorInputProtocol,
        wireframe: GiftPrepareShareWireframeProtocol,
        viewModelFactory: GiftPrepareShareViewModelFactoryProtocol,
        flowStyle: GiftPrepareShareViewStyle,
        localizationManager: LocalizationManagerProtocol
    ) {
        self.interactor = interactor
        self.wireframe = wireframe
        self.viewModelFactory = viewModelFactory
        self.flowStyle = flowStyle
        self.localizationManager = localizationManager
    }
}

// MARK: - Private

private extension GiftPrepareSharePresenter {
    func provideViewModel() {
        guard
            let gift,
            let chainAsset,
            let viewModel = viewModelFactory.createViewModel(
                for: chainAsset,
                gift: gift,
                locale: localizationManager.selectedLocale
            )
        else { return }

        self.viewModel = viewModel

        view?.didReceive(viewModel: viewModel)
    }

    func presentClaimError(_ giftClaimError: GiftClaimError) {
        let localizedStrings = R.string(preferredLanguages: localizationManager.selectedLocale.rLanguages).localizable

        switch giftClaimError {
        case .alreadyClaimed:
            wireframe.showError(
                from: view,
                title: localizedStrings.giftErrorAlreadyClaimedTitle(),
                message: localizedStrings.giftErrorAlreadyClaimedMessage(),
                actionTitle: localizedStrings.commonGotIt()
            )
        case let .giftClaimFailed(_, monitorError as EvmTransactionMonitorError) where monitorError.mayStillLand:
            wireframe.present(
                error: monitorError,
                from: view,
                locale: localizationManager.selectedLocale
            )
        default:
            if flowStyle == .share {
                presentReclaimRetryable()
            } else {
                wireframe.present(
                    error: giftClaimError,
                    from: view,
                    locale: localizationManager.selectedLocale
                )
            }
        }
    }

    func presentPendingSpend() {
        let strings = R.string(preferredLanguages: localizationManager.selectedLocale.rLanguages).localizable
        wireframe.showError(
            from: view,
            title: strings.commonTransactionTakingLongerTitle(),
            message: strings.giftErrorTransactionPendingMessage(),
            actionTitle: strings.commonGotIt()
        )
    }

    func presentReclaimRetryable() {
        wireframe.showRetryableError(
            from: view,
            locale: localizationManager.selectedLocale,
            retryAction: { [weak self] in self?.actionReclaim() }
        )
    }

    func presentReclaimDialog(amount: BigUInt, continueAction: @escaping () -> Void) {
        guard let chainAsset else { return }

        let displayAmount = viewModelFactory.reclaimAmount(
            amount,
            chainAsset: chainAsset,
            locale: localizationManager.selectedLocale
        )

        let localizedStrings = R.string(
            preferredLanguages: localizationManager.selectedLocale.rLanguages
        ).localizable

        let cancelAction = AlertPresentableAction(
            title: localizedStrings.commonCancel(),
            style: .cancel,
            handler: {}
        )
        let continueAction = AlertPresentableAction(
            title: localizedStrings.commonContinue(),
            style: .normal,
            handler: { continueAction() }
        )

        let alertViewModel = AlertPresentableViewModel(
            title: localizedStrings.giftReclaimDialogTitle(displayAmount),
            message: localizedStrings.giftReclaimDialogMessage(),
            actions: [cancelAction, continueAction],
            closeAction: nil
        )

        wireframe.present(
            viewModel: alertViewModel,
            style: .alert,
            from: view
        )
    }
}

// MARK: - GiftPrepareSharePresenterProtocol

extension GiftPrepareSharePresenter: GiftPrepareSharePresenterProtocol {
    func setup() {
        interactor.setup()
    }

    func actionShare() {
        guard let gift, let chainAsset, viewModel?.actionTitle != nil, !isBusy else { return }

        isBusy = true
        interactor.share(gift: gift, chainAsset: chainAsset)
    }

    func actionReclaim() {
        guard let gift, viewModel?.actionTitle != nil, !isBusy else { return }

        isBusy = true
        view?.didReceive(reclaimLoading: true)
        interactor.reclaim(gift: gift, confirmedAmount: nil)
    }
}

// MARK: - GiftPrepareShareInteractorOutputProtocol

extension GiftPrepareSharePresenter: GiftPrepareShareInteractorOutputProtocol {
    func didReceive(_ data: GiftPrepareShareInteractorOutputData) {
        chainAsset = data.chainAsset
        gift = data.gift

        provideViewModel()
    }

    func didReceiveReclaimAmount(_ amount: BigUInt) {
        isBusy = false
        view?.didReceive(reclaimLoading: false)

        guard let gift else { return }
        guard amount > 0 else {
            didReceive(GiftSpendError.insufficientFee)
            return
        }

        presentReclaimDialog(amount: amount) { [weak self] in
            guard let self, viewModel?.actionTitle != nil, !isBusy else { return }

            isBusy = true
            view?.didReceive(reclaimLoading: true)
            interactor.reclaim(gift: gift, confirmedAmount: amount)
        }
    }

    func didFailShare(_ error: Error) {
        isBusy = false

        switch error {
        case EvmGiftSpendError.pending:
            presentPendingSpend()
        case GiftClaimError.alreadyClaimed:
            presentClaimError(.alreadyClaimed)
        case GiftSpendError.insufficientBalance:
            let strings = R.string(preferredLanguages: localizationManager.selectedLocale.rLanguages).localizable
            wireframe.showError(
                from: view,
                title: strings.commonErrorGeneralTitle(),
                message: strings.giftErrorShareBalanceMessage(),
                actionTitle: strings.commonGotIt()
            )
        default:
            wireframe.showRetryableError(
                from: view,
                locale: localizationManager.selectedLocale,
                retryAction: { [weak self] in self?.actionShare() }
            )
        }
    }

    func didReceive(_ sharingPayload: GiftSharingPayload) {
        isBusy = false
        guard let gift, let chainAsset else { return }

        let items = viewModelFactory.createShareItems(
            from: sharingPayload,
            gift: gift,
            chainAsset: chainAsset,
            locale: localizationManager.selectedLocale
        )

        wireframe.share(
            items: items,
            from: view,
            with: nil
        )
    }

    func didReceiveClaimSuccess() {
        let successText = R.string(
            preferredLanguages: localizationManager.selectedLocale.rLanguages
        ).localizable.giftReclaimSuccessStatus()

        wireframe.completeReclaim(
            from: view,
            with: successText
        )
    }

    func didReceive(_ error: Error) {
        isBusy = false
        view?.didReceive(reclaimLoading: false)

        let localizedStrings = R.string(
            preferredLanguages: localizationManager.selectedLocale.rLanguages
        ).localizable

        if case EvmGiftSpendError.pending = error {
            presentPendingSpend()
        } else if case GiftSpendError.insufficientFee = error {
            wireframe.showError(
                from: view,
                title: localizedStrings.commonNotEnoughFeeTitle(),
                message: localizedStrings.giftErrorReclaimFeeMessage(),
                actionTitle: localizedStrings.commonGotIt()
            )
        } else if let giftClaimError = error as? GiftClaimError {
            presentClaimError(giftClaimError)
        } else if let giftClaimError = error as? GiftReclaimWalletCheckError {
            guard case let .noAccountForChain(_, name) = giftClaimError else {
                presentReclaimRetryable()
                return
            }

            wireframe.showError(
                from: view,
                title: localizedStrings.giftReclaimNoAccountAlertTitle(),
                message: localizedStrings.giftReclaimNoAccountAlertMessage(name),
                actionTitle: localizedStrings.commonGotIt()
            )
        } else if flowStyle == .share {
            presentReclaimRetryable()
        } else {
            wireframe.present(
                error: error,
                from: view,
                locale: localizationManager.selectedLocale
            )
        }
    }
}
