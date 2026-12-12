import Foundation

extension SwapSetupPresenter {
    func createTokenSelectionContext(current: ChainAsset?, counterpart: ChainAsset?) -> SwapTokenSelectionContext {
        SwapTokenSelectionContext(current: current, counterpart: counterpart, amount: tokenSelectionAmount)
    }
}

private extension SwapSetupPresenter {
    var tokenSelectionAmount: SwapTokenSelectionAmount? {
        let impliedDirection: AssetConversion.Direction = payAmountInput == nil && receiveAmountInput != nil
            ? .buy
            : .sell

        switch quoteArgs?.direction ?? impliedDirection {
        case .buy:
            return receiveAmountInput.map { SwapTokenSelectionAmount(value: $0, direction: .buy) }
        case .sell:
            guard case let .absolute(value) = payAmountInput else {
                return nil
            }

            return SwapTokenSelectionAmount(value: value, direction: .sell)
        }
    }
}
