import Foundation

extension AssetExchangeQuote {
    var exchangerDetails: ExchangerQuote? {
        route.items.lazy.compactMap { item -> ExchangerQuote? in
            guard case let .exchanger(quote) = item.details else {
                return nil
            }

            return quote
        }.first
    }

    var exchangeMetaOperation: AssetExchangeMetaOperationProtocol? {
        metaOperations.first { $0.label == .exchange }
    }

    var exchangerPair: ExchangerPair? {
        exchangeMetaOperation.map {
            ExchangerPair(pay: $0.assetIn.chainAssetId, receive: $0.assetOut.chainAssetId)
        }
    }

    var exchangerReceiveEstimate: Balance? {
        guard let details = exchangerDetails, let exchangeOperation = exchangeMetaOperation else {
            return nil
        }

        let netAmountOut = commissionNetFlow().netFinalAmountOut

        guard exchangeOperation.amountOut > 0 else {
            return netAmountOut
        }

        return netAmountOut * details.receiveEstimate / exchangeOperation.amountOut
    }

    var netReceiveEstimate: Balance {
        exchangerReceiveEstimate ?? commissionNetFlow().netFinalAmountOut
    }
}
