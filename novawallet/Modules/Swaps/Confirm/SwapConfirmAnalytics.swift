import Foundation
import NovaModuleSeam

final class SwapConfirmAnalytics {
    private let prices: AssetExchangePriceStoring
    private let funnel: FunnelTracker<SwapFunnel>

    init(initState: SwapConfirmInitState, prices: AssetExchangePriceStoring) {
        self.prices = prices
        funnel = FunnelTracker(
            subject: .init(slippage: initState.slippage.decimalValue.map { $0 * 100 }),
            stage: .confirm,
            proceedsOn: .confirmed
        )
    }
}

extension SwapConfirmAnalytics: SwapConfirmPresenterProtocolObserver {
    func observe(_ call: SwapConfirmPresenterProtocolCall, phase: ModuleSeamPhase) {
        guard phase == .will, case .confirm = call else { return }

        funnel.subject.startedAt = Date()
    }
}

extension SwapConfirmAnalytics: SwapConfirmInteractorInputProtocolObserver {
    func observe(_ call: SwapConfirmInteractorInputProtocolCall, phase: ModuleSeamPhase) {
        guard phase == .will, case let .initiateSwapSubmission(model) = call else { return }

        funnel.subject.quote = .init(
            pay: model.chainAssetIn,
            receive: model.chainAssetOut,
            quote: model.quote,
            prices: prices
        )
        funnel.record(.confirmed)
    }
}

extension SwapConfirmAnalytics: SwapConfirmInteractorOutProtocolObserver {
    func observe(_ call: SwapConfirmInteractorOutProtocolCall, phase: ModuleSeamPhase) {
        guard phase == .will, case let .didCompleteSwapSubmission(result) = call else { return }

        switch result {
        case .success:
            funnel.record(.completed)
        case let .failure(error):
            funnel.record(.failed(error))
        }
    }
}
