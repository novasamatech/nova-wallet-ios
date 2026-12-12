import Foundation
import Foundation_iOS

final class SwapRouteDetailsPresenter {
    weak var view: SwapRouteDetailsViewProtocol?

    let wireframe: SwapRouteDetailsWireframeProtocol
    let quote: AssetExchangeQuote
    let fee: AssetExchangeFee?
    let prices: [ChainAssetId: PriceData]
    let exchangerRecipient: AccountAddress?
    let exchangerTermsURL: URL
    let viewModelFactory: SwapRouteDetailsViewModelFactoryProtocol

    init(
        wireframe: SwapRouteDetailsWireframeProtocol,
        quote: AssetExchangeQuote,
        fee: AssetExchangeFee?,
        prices: [ChainAssetId: PriceData],
        exchangerRecipient: AccountAddress?,
        exchangerTermsURL: URL,
        viewModelFactory: SwapRouteDetailsViewModelFactoryProtocol,
        localizationManager: LocalizationManagerProtocol
    ) {
        self.wireframe = wireframe
        self.quote = quote
        self.fee = fee
        self.prices = prices
        self.exchangerRecipient = exchangerRecipient
        self.exchangerTermsURL = exchangerTermsURL
        self.viewModelFactory = viewModelFactory
        self.localizationManager = localizationManager
    }

    private func provideViewModel() {
        let netFlow = quote.commissionNetFlow()

        let viewModel = quote.metaOperations.enumerated().flatMap { index, operation in
            let operationFee = fee?.operationFees[safe: index]
            let netAmountIn = netFlow.netAmountIn(at: index)
            let netAmountOut = netFlow.netAmountOut(at: index)

            guard operation.label != .exchange else {
                let params = SwapRouteDetailsOperationParams(
                    operation: operation,
                    fee: operationFee,
                    netAmountIn: netAmountIn,
                    netAmountOut: netAmountOut
                )

                return viewModelFactory.createExchangerViewModels(
                    for: params,
                    recipient: exchangerRecipient,
                    locale: selectedLocale
                )
            }

            return [
                viewModelFactory.createViewModel(
                    for: operation,
                    fee: operationFee,
                    netAmountIn: netAmountIn,
                    netAmountOut: netAmountOut,
                    locale: selectedLocale
                )
            ]
        }

        view?.didReceive(viewModel: viewModel)
    }
}

extension SwapRouteDetailsPresenter: SwapRouteDetailsPresenterProtocol {
    func setup() {
        view?.didReceiveExchangerNote(isVisible: quote.hasExchangeOperation)
        provideViewModel()
    }

    func openExchangerTerms() {
        guard let view else {
            return
        }

        wireframe.showWeb(url: exchangerTermsURL, from: view, style: .automatic)
    }
}

extension SwapRouteDetailsPresenter: Localizable {
    func applyLocalization() {
        if let view, view.isSetup {
            provideViewModel()
        }
    }
}
