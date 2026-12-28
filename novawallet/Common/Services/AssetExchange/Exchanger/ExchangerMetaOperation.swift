import Foundation

final class ExchangerMetaOperation: AssetExchangeBaseMetaOperation {
    let requiresOriginAccountKeepAlive: Bool

    init(
        assetIn: ChainAsset,
        assetOut: ChainAsset,
        amountIn: Balance,
        amountOut: Balance,
        requiresOriginAccountKeepAlive: Bool
    ) {
        self.requiresOriginAccountKeepAlive = requiresOriginAccountKeepAlive

        super.init(assetIn: assetIn, assetOut: assetOut, amountIn: amountIn, amountOut: amountOut)
    }
}

extension ExchangerMetaOperation: AssetExchangeMetaOperationProtocol {
    var label: AssetExchangeMetaOperationLabel { .exchange }
}
