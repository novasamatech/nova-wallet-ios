import Foundation

enum SwapTokenSelectionSide {
    case pay
    case receive
}

struct SwapTokenSelectionAmount {
    let value: Decimal
    let direction: AssetConversion.Direction
}

struct SwapTokenSelectionContext {
    let current: ChainAsset?
    let counterpart: ChainAsset?
    let amount: SwapTokenSelectionAmount?

    init(current: ChainAsset?, counterpart: ChainAsset?, amount: SwapTokenSelectionAmount? = nil) {
        self.current = current
        self.counterpart = counterpart
        self.amount = amount
    }
}

enum SwapTokenSelectionResult {
    case selected(ChainAsset)
    case selectedClearingCounterpart(ChainAsset)
}

extension SwapTokenSelectionResult {
    var chainAsset: ChainAsset {
        switch self {
        case let .selected(chainAsset), let .selectedClearingCounterpart(chainAsset):
            chainAsset
        }
    }

    var clearsCounterpart: Bool {
        switch self {
        case .selected:
            false
        case .selectedClearingCounterpart:
            true
        }
    }

    func formInitState(
        side: SwapTokenSelectionSide,
        context: SwapTokenSelectionContext
    ) -> SwapSetupInitState {
        let counterpart = clearsCounterpart ? nil : context.counterpart
        let amount = clearsCounterpart ? nil : context.amount

        return switch side {
        case .pay:
            SwapSetupInitState(
                payChainAsset: chainAsset,
                receiveChainAsset: counterpart,
                amount: amount?.value,
                direction: amount?.direction,
                checksAddedPayAccount: counterpart != nil && chainAsset.chain.isEthereumBased
            )
        case .receive:
            SwapSetupInitState(
                payChainAsset: counterpart,
                receiveChainAsset: chainAsset,
                amount: amount?.value,
                direction: amount?.direction
            )
        }
    }
}

protocol SwapTokenSelectionFlowProtocol: AnyObject {
    func showTokenSelection(
        from view: ControllerBackedProtocol?,
        side: SwapTokenSelectionSide,
        context: SwapTokenSelectionContext,
        completion: @escaping (SwapTokenSelectionResult) -> Void
    )
}
