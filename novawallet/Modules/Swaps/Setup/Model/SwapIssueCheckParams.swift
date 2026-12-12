import Foundation

struct SwapIssueCheckParams {
    let payChainAsset: ChainAsset?
    let receiveChainAsset: ChainAsset?
    let payAmount: Decimal?
    let receiveAmount: Decimal?
    let payAssetBalance: AssetBalance?
    let receiveAssetBalance: AssetBalance?
    let payAssetExistense: AssetBalanceExistence?
    let receiveAssetExistense: AssetBalanceExistence?
    let quoteResult: Result<AssetExchangeQuote, Error>?
    let fee: AssetExchangeFee?
    let isFeePending: Bool
    let refreshOrigin: SwapRefreshOrigin
    let isPayAmountHidden: Bool
    let wasShowingInsufficientBalance: Bool
    let isAwaitingPayBalance: Bool
    let exchangerRefusal: ExchangerRegionRefusal?
}

extension SwapIssueCheckParams {
    var hasEnteredAmount: Bool {
        Self.isQuotable(amount: payAmount, chainAsset: payChainAsset) ||
            Self.isQuotable(amount: receiveAmount, chainAsset: receiveChainAsset)
    }

    var isQuoting: Bool {
        payChainAsset != nil && receiveChainAsset != nil && hasEnteredAmount && (quoteResult == nil || isFeePending)
    }

    var quoteFailure: SwapQuoteFailure? {
        guard case let .failure(error) = quoteResult else {
            return nil
        }

        let failure = SwapQuoteFailure(error: error)

        guard
            failure == .noRoute,
            let payId = payChainAsset?.chainAssetId,
            let receiveId = receiveChainAsset?.chainAssetId,
            exchangerRefusal?.refuses(pay: payId, receive: receiveId) == true else {
            return failure
        }

        return .exchangerRegionRefused
    }

    var hasNoRoute: Bool {
        switch quoteFailure {
        case .noRoute, .exchangerRegionRefused:
            true
        default:
            false
        }
    }
}

private extension SwapIssueCheckParams {
    static func isQuotable(amount: Decimal?, chainAsset: ChainAsset?) -> Bool {
        guard let amount, amount > 0 else {
            return false
        }

        guard let chainAsset else {
            return true
        }

        let amountInPlank = amount.toSubstrateAmount(precision: chainAsset.assetDisplayInfo.assetPrecision) ?? 0

        return amountInPlank > 0
    }
}
