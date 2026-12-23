import Foundation
import Foundation_iOS

struct SwapRouteDetailsViewFactory {
    static func createView(
        for quote: AssetExchangeQuote,
        fee: AssetExchangeFee?,
        state: SwapTokensFlowStateProtocol
    ) -> SwapRouteDetailsViewProtocol? {
        createView(
            source: .quote(quote, fee: fee, recipient: createExchangerRecipient(for: quote)),
            state: state
        )
    }

    static func createView(
        source: SwapRouteDetailsPresenter.Source,
        state: SwapTokensFlowStateProtocol
    ) -> SwapRouteDetailsViewProtocol? {
        guard let currencyManager = CurrencyManager.shared else { return nil }

        let viewModelFactory = SwapRouteDetailsViewModelFactory(
            priceAssetInfoFactory: PriceAssetInfoFactory(currencyManager: currencyManager),
            priceStore: state.priceStore,
            percentFormatter: NumberFormatter.percentSingle.localizableResource()
        )

        let presenter = SwapRouteDetailsPresenter(
            wireframe: SwapRouteDetailsWireframe(),
            source: source,
            exchangerTermsURL: ApplicationConfig.shared.exchangerTermsURL,
            viewModelFactory: viewModelFactory,
            localizationManager: LocalizationManager.shared
        )

        let view = SwapRouteDetailsViewController(
            presenter: presenter,
            localizationManager: LocalizationManager.shared
        )

        presenter.view = view

        return view
    }

    private static func createExchangerRecipient(for quote: AssetExchangeQuote) -> AccountAddress? {
        guard
            let receiveChain = quote.metaOperations.first(where: { $0.label == .exchange })?.assetOut.chain,
            let wallet = SelectedWalletSettings.shared.value else {
            return nil
        }

        return wallet.fetch(for: receiveChain.accountRequest())?.toAddress()
    }
}
