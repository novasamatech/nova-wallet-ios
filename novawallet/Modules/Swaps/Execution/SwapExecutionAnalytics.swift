import Foundation
import NovaModuleSeam

final class SwapExecutionAnalytics: AnalyticsTracking {
    private let model: SwapExecutionModel
    private let prices: AssetExchangePriceStoring
    private var startedAt: Date?

    init(model: SwapExecutionModel, prices: AssetExchangePriceStoring) {
        self.model = model
        self.prices = prices
    }
}

extension SwapExecutionAnalytics: SwapExecutionInteractorInputProtocolObserver {
    func observe(_ call: SwapExecutionInteractorInputProtocolCall, phase: ModuleSeamPhase) {
        guard phase == .will, case .submit = call else { return }

        startedAt = Date()
    }
}

extension SwapExecutionAnalytics: SwapExecutionInteractorOutputProtocolObserver {
    func observe(_ call: SwapExecutionInteractorOutputProtocolCall, phase: ModuleSeamPhase) {
        guard phase == .will, let startedAt else { return }

        switch call {
        case .didCompleteFullExecution:
            let quote = SwapFunnel.Quote(
                pay: model.chainAssetIn,
                receive: model.chainAssetOut,
                quote: model.quote,
                prices: prices
            )
            trackAnalytics(SwapFunnel.completed(.init(quote: quote, startedAt: startedAt)))
        case let .didFailExecution(failure):
            trackAnalytics(.swapFailed(
                reason: failure.error.analyticsSwapFailureReason,
                routeKind: model.quote.analyticsRouteKind
            ))
        case .didHandOff:
            // The order tracker owns the terminal result after handoff.
            break
        case .didStartExecution, .didReceive, .didReceiveStatusConnection:
            return
        }

        self.startedAt = nil
    }
}
