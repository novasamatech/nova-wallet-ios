import Foundation

protocol GiftClaimViewProtocol: ControllerBackedProtocol {
    func didReceive(viewModel: GiftClaimViewModel)
    func didReceiveUnpacking(viewModel: LottieAnimationFrameRange)
    func didStartLoading()
    func didStopLoading()
}

protocol GiftClaimPresenterProtocol: AnyObject {
    func setup()
    func actionClaim()
    func actionSelectWallet()
    func actionManageWallets()
    func endUnpacking()
}

protocol GiftClaimInteractorInputProtocol: AnyObject {
    func setup()
    func changeWallet(to wallet: MetaAccountModel?)
    func claimGift(with giftDescription: ClaimableGiftDescription)
}

protocol GiftClaimInteractorOutputProtocol: AnyObject {
    func didReceive(selectedWallet: MetaAccountModel?)
    func didClaimSuccessfully()
    func didReceive(_ claimSetupResult: GiftClaimInteractor.ClaimSetupResult)
    func didReceive(setupError: Error)
    func didReceive(claimError: Error)
}

protocol GiftClaimWireframeProtocol: AlertPresentable,
    ErrorPresentable,
    GiftWalletChoosePresentable,
    ModalAlertPresenting,
    CommonRetryable {
    func showClaimFeeError(_ model: AlertPresentableViewModel, from view: ControllerBackedProtocol?)
    func dismissClaim(from view: ControllerBackedProtocol?)
    func showManageWallets(from view: ControllerBackedProtocol?)

    func complete(
        from view: ControllerBackedProtocol?,
        with successText: String
    )

    func showError(
        from view: ControllerBackedProtocol?,
        title: String,
        message: String,
        actionTitle: String
    )

    func showRetryableError(
        from view: ControllerBackedProtocol?,
        locale: Locale,
        retryAction: @escaping () -> Void,
        skipAction: @escaping () -> Void
    )
}
