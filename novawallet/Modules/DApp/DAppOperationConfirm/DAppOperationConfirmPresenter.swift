import Foundation
import BigInt
import Foundation_iOS
import SubstrateSdk

final class DAppOperationConfirmPresenter {
    weak var view: DAppOperationConfirmViewProtocol?
    let wireframe: DAppOperationConfirmWireframeProtocol
    let interactor: DAppOperationConfirmInteractorInputProtocol
    let logger: LoggerProtocol?
    let chain: DAppEitherChain

    private(set) weak var delegate: DAppOperationConfirmDelegate?

    let viewModelFactory: DAppOperationConfirmViewModelFactoryProtocol
    let balanceViewModelFacade: BalanceViewModelFactoryFacadeProtocol
    let signAnalyticsContext: DAppSignAnalyticsContext?

    private let showsMaximumFee: Bool
    private var feeRevision = UUID()
    private var confirmationModel: DAppOperationConfirmModel?
    private var feeModel: FeeOutputModel?
    private var priceData: PriceData?
    var didTrackSignOutcome: Bool = false

    init(
        interactor: DAppOperationConfirmInteractorInputProtocol,
        wireframe: DAppOperationConfirmWireframeProtocol,
        delegate: DAppOperationConfirmDelegate,
        viewModelFactory: DAppOperationConfirmViewModelFactoryProtocol,
        balanceViewModelFacade: BalanceViewModelFactoryFacadeProtocol,
        chain: DAppEitherChain,
        signAnalyticsContext: DAppSignAnalyticsContext?,
        localizationManager: LocalizationManagerProtocol,
        showsMaximumFee: Bool = false,
        logger: LoggerProtocol? = nil
    ) {
        self.interactor = interactor
        self.wireframe = wireframe
        self.delegate = delegate
        self.viewModelFactory = viewModelFactory
        self.balanceViewModelFacade = balanceViewModelFacade
        self.chain = chain
        self.signAnalyticsContext = signAnalyticsContext
        self.showsMaximumFee = showsMaximumFee
        self.logger = logger

        self.localizationManager = localizationManager
    }

    private func provideConfirmationViewModel() {
        guard let model = confirmationModel else {
            return
        }

        let viewModel = viewModelFactory.createViewModel(from: model)
        view?.didReceive(confirmationViewModel: viewModel)
    }

    private func refreshFee() {
        feeModel = nil
        provideFeeViewModel()

        interactor.estimateFee()
    }

    private func provideFeeViewModel() {
        guard let feeModel = feeModel else {
            view?.didReceive(feeViewModel: .loading(blocksConfirmation: showsMaximumFee))
            return
        }

        let assetInfo = confirmationModel?.feeAsset?.assetDisplayInfo ?? chain.utilityAssetBalanceInfo

        guard feeModel.value.amount > 0, let assetInfo else {
            view?.didReceive(feeViewModel: .empty)
            return
        }

        let amountDecimal = feeModel.value.displayAmount.decimal(assetInfo: assetInfo)

        let viewModel = balanceViewModelFacade.balanceFromPrice(
            targetAssetInfo: assetInfo,
            amount: amountDecimal,
            priceData: priceData
        ).value(for: selectedLocale)

        let maximum = showsMaximumFee ? balanceViewModelFacade.amountFromValue(
            targetAssetInfo: assetInfo,
            value: feeModel.value.amount.decimal(assetInfo: assetInfo),
            roundingMode: .up
        ).value(for: selectedLocale) : nil

        view?.didReceive(feeViewModel: .loaded(value: viewModel, maximum: maximum))
    }

    private func showConfirmationError(_ error: ErrorContentConvertible) {
        let rejectAction = AlertPresentableAction(
            title: R.string(preferredLanguages: selectedLocale.rLanguages).localizable.commonReject()
        ) { [weak self] in
            self?.interactor.reject()
        }

        let errorContent = error.toErrorContent(for: selectedLocale)

        let viewModel = AlertPresentableViewModel(
            title: errorContent.title,
            message: errorContent.message,
            actions: [rejectAction],
            closeAction: R.string(preferredLanguages: selectedLocale.rLanguages).localizable.commonClose()
        )

        wireframe.present(viewModel: viewModel, style: .alert, from: view)
    }
}

extension DAppOperationConfirmPresenter: DAppOperationConfirmPresenterProtocol {
    func setup() {
        trackSignRequestShown()

        provideConfirmationViewModel()
        provideFeeViewModel()

        interactor.setup()
    }

    func confirm() {
        guard !showsMaximumFee || feeModel != nil else {
            return
        }

        let optValidation = feeModel?.validationProvider?.getValidations(
            for: view,
            onRefresh: { [weak self] in
                self?.refreshFee()
            },
            locale: selectedLocale
        )

        if let validation = optValidation {
            DataValidationRunner(validators: [validation]).runValidation { [weak self, feeRevision] in
                guard let self, self.feeRevision == feeRevision, self.feeModel != nil else {
                    return
                }

                self.interactor.confirm()
            }
        } else {
            interactor.confirm()
        }
    }

    func reject() {
        interactor.reject()
    }

    func activateTxDetails() {
        interactor.prepareTxDetails()
    }

    func showAccountOptions() {
        guard
            let address = confirmationModel?.chainAddress,
            let chain = chain.nativeChain,
            let view = view else {
            return
        }

        wireframe.presentAccountOptions(
            from: view,
            address: address,
            chain: chain,
            locale: selectedLocale
        )
    }
}

extension DAppOperationConfirmPresenter: DAppOperationConfirmInteractorOutputProtocol {
    func didReceive(modelResult: Result<DAppOperationConfirmModel, Error>) {
        switch modelResult {
        case let .success(model):
            confirmationModel = model
        case let .failure(error):
            confirmationModel = nil

            if let contentConvertible = error as? ErrorContentConvertible {
                showConfirmationError(contentConvertible)
            }

            logger?.error("Confirmation error: \(error)")
        }

        provideConfirmationViewModel()
        provideFeeViewModel()
    }

    func didReceive(feeResult: Result<FeeOutputModel, Error>) {
        feeRevision = UUID()

        switch feeResult {
        case let .success(fee):
            feeModel = fee
        case .failure:
            feeModel = nil

            wireframe.presentFeeStatus(
                on: view,
                locale: selectedLocale
            ) { [weak self] in
                self?.refreshFee()
            }
        }

        provideFeeViewModel()
    }

    func didReceive(priceResult: Result<PriceData?, Error>) {
        switch priceResult {
        case let .success(priceData):
            self.priceData = priceData
        case let .failure(error):
            priceData = nil

            if !wireframe.present(error: error, from: view, locale: selectedLocale) {
                logger?.error("Price error: \(error)")
            }
        }

        provideFeeViewModel()
    }

    func didReceive(responseResult: Result<DAppOperationResponse, Error>, for request: DAppOperationRequest) {
        trackSignOutcome(for: responseResult)

        switch responseResult {
        case let .success(response):
            delegate?.didReceiveConfirmationResponse(response, for: request)
            wireframe.close(view: view)

        case let .failure(error):
            let isSigningError = wireframe.handleExtrinsicSigningErrorPresentation(
                error,
                view: view,
                closeAction: nil
            ) { [weak self] _ in
                self?.interactor.reject()
            }

            guard !isSigningError else {
                return
            }

            if !wireframe.present(error: error, from: view, locale: selectedLocale) {
                logger?.error("Response error: \(error)")
            }
        }
    }

    func didReceive(txDetailsResult: Result<JSON, Error>) {
        switch txDetailsResult {
        case let .success(txDetails):
            wireframe.showTxDetails(from: view, json: txDetails)
        case let .failure(error):
            if !wireframe.present(error: error, from: view, locale: selectedLocale) {
                logger?.error("Tx details error: \(error)")
            }
        }
    }
}

extension DAppOperationConfirmPresenter: Localizable {
    func applyLocalization() {
        if let view = view, view.isSetup {
            provideConfirmationViewModel()
            provideFeeViewModel()
        }
    }
}
