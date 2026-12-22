import Foundation
import Foundation_iOS

final class SwapRouteDetailsPresenter {
    enum Source {
        case quote(AssetExchangeQuote, fee: AssetExchangeFee?, recipient: AccountAddress?)
        case history(SwapOperationContextObservable)
    }

    weak var view: SwapRouteDetailsViewProtocol?

    let wireframe: SwapRouteDetailsWireframeProtocol
    let source: Source
    let exchangerTermsURL: URL
    let viewModelFactory: SwapRouteDetailsViewModelFactoryProtocol

    init(
        wireframe: SwapRouteDetailsWireframeProtocol,
        source: Source,
        exchangerTermsURL: URL,
        viewModelFactory: SwapRouteDetailsViewModelFactoryProtocol,
        localizationManager: LocalizationManagerProtocol
    ) {
        self.wireframe = wireframe
        self.source = source
        self.exchangerTermsURL = exchangerTermsURL
        self.viewModelFactory = viewModelFactory
        self.localizationManager = localizationManager
    }

    deinit {
        if case let .history(observable) = source {
            observable.removeObserver(by: self)
        }
    }

    private func provideViewModel() {
        switch source {
        case let .history(observable):
            let context = observable.state.value
            view?.didReceiveExchangerDetails(isExchange: true, isEstimate: context.receivedAmount == nil)
            view?.didReceive(viewModel: viewModelFactory.createHistoryViewModel(from: context, locale: selectedLocale))
        case let .quote(quote, fee, recipient):
            view?.didReceiveExchangerDetails(isExchange: quote.hasExchangeOperation, isEstimate: true)
            provideQuote(quote, fee: fee, recipient: recipient)
        }
    }

    private func provideQuote(_ quote: AssetExchangeQuote, fee: AssetExchangeFee?, recipient: AccountAddress?) {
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
                    recipient: recipient,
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
        if case let .history(observable) = source {
            observable.addObserver(with: self, queue: .main) { [weak self] _, _ in
                self?.provideViewModel()
            }
        } else {
            viewModelFactory.priceStore.observePrices(for: self) { [weak self] in
                self?.provideViewModel()
            }
        }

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
