import Foundation
import NovaAnalytics

extension AssetExchangeQuote {
    var analyticsRouteKind: SwapRouteKind {
        guard hasExchangeOperation else {
            return .onChain
        }

        return metaOperations.count > 1 ? .mixed : .exchanger
    }
}

extension SwapHistoryRouteKind {
    var analyticsRouteKind: SwapRouteKind {
        switch self {
        case .onChain:
            .onChain
        case .exchanger:
            .exchanger
        case .mixed:
            .mixed
        }
    }
}
