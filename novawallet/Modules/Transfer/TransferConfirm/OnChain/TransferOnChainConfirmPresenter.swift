import Foundation
import Foundation_iOS
import SubstrateSdk
import BigInt
import Operation_iOS

final class TransferOnChainConfirmPresenter: OnChainTransferPresenter {
    weak var view: TransferConfirmOnChainViewProtocol?
    let wireframe: TransferConfirmWireframeProtocol
    let interactor: TransferConfirmOnChainInteractorInputProtocol

    let displayAddressViewModelFactory: DisplayAddressViewModelFactoryProtocol

    let recepientAccountAddress: AccountAddress
    let wallet: MetaAccountModel
    let amount: OnChainTransferAmount<Decimal>

    private lazy var walletIconGenerator = NovaIconGenerator()
    let transferCompletion: TransferCompletionClosure?
    let analyticsFlow: TransferAnalyticsFlow

    private var isSubmitting: Bool = false

    init(
        interactor: TransferConfirmOnChainInteractorInputProtocol,
        wireframe: TransferConfirmWireframeProtocol,
        wallet: MetaAccountModel,
        recepient: AccountAddress,
        amount: OnChainTransferAmount<Decimal>,
        displayAddressViewModelFactory: DisplayAddressViewModelFactoryProtocol,
        chainAsset: ChainAsset,
        feeAsset: ChainAsset,
        networkViewModelFactory: NetworkViewModelFactoryProtocol,
        sendingBalanceViewModelFactory: BalanceViewModelFactoryProtocol,
        utilityBalanceViewModelFactory: BalanceViewModelFactoryProtocol?,
        senderAccountAddress: AccountAddress,
        dataValidatingFactory: TransferDataValidatorFactoryProtocol,
        localizationManager: LocalizationManagerProtocol,
        transferCompletion: TransferCompletionClosure?,
        analyticsFlow: TransferAnalyticsFlow,
        logger: LoggerProtocol? = nil
    ) {
        self.interactor = interactor
        self.wireframe = wireframe
        self.wallet = wallet
        recepientAccountAddress = recepient
        self.amount = amount
        self.displayAddressViewModelFactory = displayAddressViewModelFactory
        self.transferCompletion = transferCompletion
        self.analyticsFlow = analyticsFlow
        super.init(
            chainAsset: chainAsset,
            feeAsset: feeAsset,
            networkViewModelFactory: networkViewModelFactory,
            sendingBalanceViewModelFactory: sendingBalanceViewModelFactory,
            utilityBalanceViewModelFactory: utilityBalanceViewModelFactory,
            senderAccountAddress: senderAccountAddress,
            dataValidatingFactory: dataValidatingFactory,
            logger: logger
        )

        self.localizationManager = localizationManager
    }

    func getRecepientAccountId() -> AccountId? {
        try? recepientAccountAddress.toAccountId(using: chainAsset.chain.chainFormat)
    }

    private func provideNetworkViewModel() {
        let viewModel = networkViewModelFactory.createViewModel(from: chainAsset.chain)
        view?.didReceiveOriginNetwork(viewModel: viewModel)
    }

    private func provideWalletViewModel() {
        let name = wallet.name

        let icon = wallet.walletIdenticonData().flatMap { try? walletIconGenerator.generateFromAccountId($0) }
        let iconViewModel = icon.map { DrawableIconViewModel(icon: $0) }
        let viewModel = StackCellViewModel(details: name, imageViewModel: iconViewModel)
        view?.didReceiveWallet(viewModel: viewModel)
    }

    private func provideSenderViewModel() {
        let displayAddress = DisplayAddress(address: senderAccountAddress, username: "")
        let viewModel = displayAddressViewModelFactory.createViewModel(from: displayAddress)
        view?.didReceiveSender(viewModel: viewModel)
    }

    private func provideRecepientViewModel() {
        let displayAddress = DisplayAddress(address: recepientAccountAddress, username: "")
        let viewModel = displayAddressViewModelFactory.createViewModel(from: displayAddress)
        view?.didReceiveRecepient(viewModel: viewModel)
    }

    private func provideNetworkFeeViewModel() {
        if let fee = fee {
            let assetInfo = feeAsset.asset.displayInfo

            let feeDecimal = Decimal.fromSubstrateAmount(
                fee.value.displayAmount,
                precision: assetInfo.assetPrecision
            ) ?? 0.0

            let viewModelFactory = sendingAssetFeeSelected
                ? sendingBalanceViewModelFactory
                : utilityBalanceViewModelFactory ?? sendingBalanceViewModelFactory

            let priceData = sendingAssetFeeSelected
                ? sendingAssetPrice
                : utilityAssetPrice

            let balanceViewModel = viewModelFactory.balanceFromPrice(
                feeDecimal,
                priceData: priceData
            ).value(for: selectedLocale)

            view?.didReceiveOriginFee(viewModel: balanceViewModel)
        } else {
            view?.didReceiveOriginFee(viewModel: nil)
        }
    }

    private func provideAmountViewModel() {
        let viewModel = sendingBalanceViewModelFactory.spendingAmountFromPrice(
            amount.value,
            priceData: sendingAssetPrice
        ).value(for: selectedLocale)

        view?.didReceiveAmount(viewModel: viewModel)
    }

    private func presentOptions(for address: AccountAddress) {
        guard let view, !isSubmitting || !chainAsset.asset.isAnyEvm else {
            return
        }

        wireframe.presentAccountOptions(
            from: view,
            address: address,
            chain: chainAsset.chain,
            locale: selectedLocale
        )
    }

    // MARK: Subsclass

    override func refreshFee() {
        let assetInfo = chainAsset.assetDisplayInfo

        guard let amountInPlank = amount.flatMap({ $0.toSubstrateAmount(precision: assetInfo.assetPrecision) }) else {
            return
        }

        interactor.estimateFee(for: amountInPlank, recepient: getRecepientAccountId())
    }

    override func askFeeRetry() {
        wireframe.presentFeeStatus(on: view, locale: selectedLocale) { [weak self] in
            self?.refreshFee()
        }
    }

    override func didReceiveFee(result: Result<FeeOutputModel, Error>) {
        super.didReceiveFee(result: result)

        if case .success = result {
            provideNetworkFeeViewModel()
        }
    }

    override func didReceiveSendingAssetPrice(_ priceData: PriceData?) {
        super.didReceiveSendingAssetPrice(priceData)

        if isUtilityTransfer {
            provideNetworkFeeViewModel()
        }

        provideAmountViewModel()
    }

    override func didReceiveUtilityAssetPrice(_ priceData: PriceData?) {
        super.didReceiveUtilityAssetPrice(priceData)

        provideNetworkFeeViewModel()
    }

    override func didCompleteSetup() {
        super.didCompleteSetup()

        refreshFee()

        interactor.change(recepient: getRecepientAccountId())
    }

    private func stopLoadingAfterFailure(_ error: Error) {
        if isSubmitting {
            isSubmitting = false

            trackSendFailed(error: error)
        }

        view?.didStopLoading()
    }

    @discardableResult
    private func presentSigningError(_ error: Error) -> Bool {
        wireframe.handleExtrinsicSigningErrorPresentationElseDefault(
            error,
            view: view,
            closeAction: .dismiss,
            locale: selectedLocale,
            completionClosure: nil
        )
    }

    override func didReceiveError(_ error: Error) {
        super.didReceiveError(error)
        stopLoadingAfterFailure(error)
        presentSigningError(error)
    }
}

extension TransferOnChainConfirmPresenter: TransferConfirmPresenterProtocol {
    func setup() {
        provideAmountViewModel()
        provideNetworkViewModel()
        provideWalletViewModel()
        provideSenderViewModel()
        provideNetworkFeeViewModel()
        provideRecepientViewModel()

        interactor.setup()
    }

    func submit() {
        let assetPrecision = chainAsset.assetDisplayInfo.assetPrecision
        guard let amountInPlank = amount.flatMap({ $0.toSubstrateAmount(precision: assetPrecision) }) else {
            return
        }

        let validators: [DataValidating] = baseValidators(
            for: amount.value,
            recepientAddress: recepientAccountAddress,
            view: view,
            selectedLocale: selectedLocale
        )

        DataValidationRunner(validators: validators).runValidation { [weak self] in
            guard let strongSelf = self else {
                return
            }

            strongSelf.view?.didStartLoading()

            strongSelf.isSubmitting = true

            strongSelf.interactor.submit(
                amount: amountInPlank,
                recepient: strongSelf.recepientAccountAddress,
                lastFee: strongSelf.fee?.value.displayAmount
            )
        }
    }

    func showSenderActions() {
        presentOptions(for: senderAccountAddress)
    }

    func showRecepientActions() {
        presentOptions(for: recepientAccountAddress)
    }
}

extension TransferOnChainConfirmPresenter: TransferConfirmOnChainInteractorOutputProtocol {
    func didFailEvmSubmission(_ error: Error) {
        stopLoadingAfterFailure(error)

        guard let view else { return }

        switch error {
        case SigningWrapperError.pinCheckNotPassed, JSONRPCEngineError.clientCancelled,
             BaseOperationError.parentOperationCancelled, URLError.cancelled:
            return
        default:
            if error is JSONRPCError || !presentSigningError(error) {
                wireframe.presentExtrinsicFailed(from: view, locale: selectedLocale)
            }
        }
    }

    func didCompleteSubmition(by sender: ExtrinsicSenderResolution?) {
        isSubmitting = false

        view?.didStopLoading()

        trackSendCompleted()

        // Note: that transferCompletion is not called for delayed transfers
        wireframe.presentExtrinsicSubmission(
            from: view,
            sender: sender,
            completionAction: .dismissWithPostNavigation { [transferCompletion, chainAsset] in
                transferCompletion?(chainAsset)
            },
            locale: selectedLocale
        )
    }
}

extension TransferOnChainConfirmPresenter: Localizable {
    func applyLocalization() {
        if let view = view, view.isSetup {
            provideNetworkFeeViewModel()
        }
    }
}
