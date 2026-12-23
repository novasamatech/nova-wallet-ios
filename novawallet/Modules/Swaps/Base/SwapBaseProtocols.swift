import Foundation
import BigInt
import NovaModuleSeam

@ModuleSeam
protocol SwapBaseInteractorInputProtocol: AnyObject {
    func setup()
    func calculateQuote(for args: AssetConversion.QuoteArgs, scope: AssetExchangeQuoteScope)
    func calculateFee(for route: AssetExchangeRoute, slippage: BigRational, feeAsset: ChainAsset)
    func cancelFeeCalculation()
    func retryAssetBalanceExistenseFetch(for chainAsset: ChainAsset)

    func requestValidatingQuote(
        for args: AssetConversion.QuoteArgs,
        scope: AssetExchangeQuoteScope,
        completion: @escaping (Result<AssetExchangeQuote, Error>) -> Void
    )

    func requestValidatingPoolTradeLimits(
        for route: AssetExchangeRoute,
        slippage: BigRational,
        completion: @escaping (SwapPoolTradeLimitCheck) -> Void
    )

    func requestValidatingIntermediateED(
        for operations: [AssetExchangeMetaOperationProtocol],
        netFlow: AssetExchangeCommissionNetFlow,
        slippage: BigRational,
        direction: AssetConversion.Direction,
        completion: @escaping SwapInterEDCheckClosure
    )
}

@ModuleSeam
protocol SwapBaseInteractorOutputProtocol: AnyObject {
    func didReceive(quote: AssetExchangeQuote, for quoteArgs: AssetConversion.QuoteArgs)
    func didReceive(fee: AssetExchangeFee, feeChainAssetId: ChainAssetId?)
    func didReceive(baseError: SwapBaseError)
    func didReceive(balance: AssetBalance?, for chainAsset: ChainAssetId)
    func didReceiveAssetBalance(existense: AssetBalanceExistence, chainAssetId: ChainAssetId)
    func didReceive(accountInfo: AccountInfo?, chainId: ChainModel.Id)
    func didReceive(collateralLimit: HydraAave.CollateralLimit, for chainAssetId: ChainAssetId)
}

protocol SwapBaseWireframeProtocol: AnyObject, SwapErrorPresentable, AlertPresentable,
    CommonRetryable, ErrorPresentable {}

extension SwapBaseWireframeProtocol {
    func presentExchangerStop(
        message: String?,
        from view: ControllerBackedProtocol?,
        locale: Locale,
        retryAction: @escaping () -> Void
    ) {
        guard let message else {
            presentRequestStatus(on: view, locale: locale, retryAction: retryAction)
            return
        }

        let strings = R.string(preferredLanguages: locale.rLanguages).localizable

        present(
            message: message,
            title: strings.commonErrorGeneralTitle(),
            closeAction: strings.commonClose(),
            from: view
        )
    }
}

enum SwapBaseError: Error {
    case quote(Error, AssetConversion.QuoteArgs)
    case fetchFeeFailed(Error, ChainAssetId?)
    case assetBalanceExistence(Error, ChainAsset)
    case collateralLimit(Error, ChainAssetId)
}
