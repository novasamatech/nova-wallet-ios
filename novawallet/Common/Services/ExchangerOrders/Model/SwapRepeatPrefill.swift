import Foundation

enum SwapRepeatPrefill: Equatable {
    case originalPairAndAmount
    case fromAsset(ChainAssetId)

    static func resolve(
        routeKind: SwapHistoryRouteKind,
        payAsset: ChainAssetId,
        order: ExchangerOrderRecord?,
        failedStepPayAsset: ChainAssetId?
    ) -> SwapRepeatPrefill {
        guard routeKind == .mixed else {
            return .originalPairAndAmount
        }

        if let order {
            let isNotFunded = order.localPhase == .depositFailed
            let isRefunded = order.state == .refunded

            return isNotFunded || isRefunded ? .fromAsset(order.payAsset) : .originalPairAndAmount
        }

        if let failedStepPayAsset, failedStepPayAsset != payAsset {
            return .fromAsset(failedStepPayAsset)
        }

        return .originalPairAndAmount
    }
}
