import Foundation

struct AssetExchangeQuote {
    let route: AssetExchangeRoute
    let metaOperations: [AssetExchangeMetaOperationProtocol]
    let metaOperationIndexByEdge: [Int]
    let executionTimes: [TimeInterval]
    let commission: AssetExchangeCommission?

    var hasExchangeOperation: Bool {
        metaOperations.contains { $0.label == .exchange }
    }

    var chargingMetaOperationIndex: Int? {
        guard
            let commission,
            metaOperationIndexByEdge.indices.contains(commission.chargingEdgeIndex) else {
            return nil
        }

        return metaOperationIndexByEdge[commission.chargingEdgeIndex]
    }

    func commissionNetFlow() -> AssetExchangeCommissionNetFlow {
        AssetExchangeCommissionNetFlow(
            operations: metaOperations,
            commission: commission,
            chargingOperationIndex: chargingMetaOperationIndex
        )
    }

    func totalExecutionTime() -> TimeInterval {
        executionTimes.reduce(0, +)
    }

    func totalExecutionTime(from index: Int) -> TimeInterval {
        let subarray = if index > 0 {
            Array(executionTimes.dropFirst(index))
        } else {
            executionTimes
        }

        return subarray.reduce(0, +)
    }

    func hasSamePath(other: AssetExchangeRoute) -> Bool {
        guard route.items.count == other.items.count else { return false }

        return zip(route.items, other.items).allSatisfy {
            $0.0.edge.identifier == $0.1.edge.identifier
        }
    }
}

extension AssetExchangeQuote {
    func minReceived(slippage: BigRational) -> Balance {
        let firstSlippageBoundIndex = switch route.direction {
        case .sell:
            0
        case .buy:
            1
        }

        var compoundedAmountOutMin: Balance?

        for (index, operation) in metaOperations.enumerated() {
            let amountOut = compoundedAmountOutMin.map { amountIn in
                operation.amountIn > 0 ? amountIn * operation.amountOut / operation.amountIn : 0
            } ?? operation.amountOut

            let isSlippageBound = index >= firstSlippageBoundIndex && operation.label == .swap

            compoundedAmountOutMin = isSlippageBound
                ? amountOut.subtractOrZero(slippage.mul(value: amountOut))
                : amountOut
        }

        let amountOut = route.amountOut
        let slippageLoss = amountOut.subtractOrZero(compoundedAmountOutMin ?? amountOut)

        return commissionNetFlow().netFinalAmountOut.subtractOrZero(slippageLoss)
    }
}
