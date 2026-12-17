import Foundation
import Operation_iOS

final class ExchangerExchangeEdge {
    let payAsset: ChainAsset
    let receiveAsset: ChainAsset
    let executionTimeEstimator: AssetExchangeTimeEstimating
    let executionContext: ExchangerExecutionContext

    init(
        payAsset: ChainAsset,
        receiveAsset: ChainAsset,
        executionTimeEstimator: AssetExchangeTimeEstimating,
        executionContext: ExchangerExecutionContext
    ) {
        self.payAsset = payAsset
        self.receiveAsset = receiveAsset
        self.executionTimeEstimator = executionTimeEstimator
        self.executionContext = executionContext
    }
}

private extension ExchangerExchangeEdge {
    var depositsOnEvm: Bool {
        payAsset.chain.isPureEvm
    }

    static func mapError(
        _ error: ExchangerApiError,
        availability: ExchangerAvailabilityProtocol,
        sendMark: ExchangerSendMark
    ) -> Error {
        switch error {
        case .regionRefused:
            availability.refuseRegion(for: sendMark)
            return ExchangerQuoteError.regionRefused
        case .pairUnavailable:
            availability.refreshCatalogueIfStale()
            return error
        case .serviceUnavailable, .rateLimited:
            return ExchangerQuoteError.unavailable(error)
        default:
            return error
        }
    }
}

extension ExchangerExchangeEdge: AssetExchangableGraphEdge {
    var origin: ChainAssetId { payAsset.chainAssetId }
    var destination: ChainAssetId { receiveAsset.chainAssetId }
    var type: AssetExchangeEdgeType { .exchanger }
    var poolId: AssetExchangePoolId? { nil }

    var weight: Int { AssetsExchange.defaultEdgeWeight * 10 }

    func addingWeight(to currentWeight: Int, predecessor _: AnyGraphEdgeProtocol?) -> Int {
        currentWeight + weight
    }

    func quote(amount: Balance, direction: AssetConversion.Direction) -> CompoundOperationWrapper<Balance> {
        let quoteWrapper = quoteWithDetails(amount: amount, direction: direction, context: AssetExchangeQuoteOptions())

        let mappingOperation = ClosureOperation<Balance> {
            try quoteWrapper.targetOperation.extractNoCancellableResultData().amount
        }

        mappingOperation.addDependency(quoteWrapper.targetOperation)

        return quoteWrapper.insertingTail(operation: mappingOperation)
    }

    func quoteWithDetails(
        amount: Balance,
        direction: AssetConversion.Direction,
        context _: AssetExchangeQuoteOptions
    ) -> CompoundOperationWrapper<AssetExchangeEdgeQuote> {
        let request = ExchangerQuoteRequest(
            payAsset: payAsset,
            receiveAsset: receiveAsset,
            requested: direction == .sell ? .pay(amount) : .receive(amount)
        )

        let sendMark = ExchangerSendMark()
        let quoteWrapper = executionContext.apiClient.createQuoteWrapper(for: request, sendMark: sendMark)

        let mappingOperation = ClosureOperation<AssetExchangeEdgeQuote> { [payAsset, executionContext] in
            let answer: ExchangerQuoteAnswer

            do {
                answer = try quoteWrapper.targetOperation.extractNoCancellableResultData()
            } catch let error as ExchangerApiError {
                throw Self.mapError(error, availability: executionContext.availability, sendMark: sendMark)
            }

            switch answer {
            case let .quote(quote):
                return AssetExchangeEdgeQuote(
                    amount: direction == .sell ? quote.receiveEstimate : quote.payAmount,
                    details: .exchanger(quote)
                )
            case let .outOfRange(reason, limits):
                throw ExchangerQuoteError.outOfRange(reason: reason, limits: limits, payAsset: payAsset)
            }
        }

        mappingOperation.addDependency(quoteWrapper.targetOperation)

        return quoteWrapper.insertingTail(operation: mappingOperation)
    }

    func beginOperation(for args: AssetExchangeAtomicOperationArgs) throws -> AssetExchangeAtomicOperationProtocol {
        ExchangerAtomicOperation(
            payAsset: payAsset,
            receiveAsset: receiveAsset,
            operationArgs: args,
            context: executionContext
        )
    }

    func appendToOperation(
        _: AssetExchangeAtomicOperationProtocol,
        args _: AssetExchangeAtomicOperationArgs
    ) -> AssetExchangeAtomicOperationProtocol? {
        nil
    }

    func shouldIgnoreFeeRequirement(after _: any AssetExchangableGraphEdge) -> Bool {
        false
    }

    func shouldIgnoreDelayedCallRequirement(after _: any AssetExchangableGraphEdge) -> Bool {
        false
    }

    func canPayNonNativeFeesInIntermediatePosition() -> Bool {
        !depositsOnEvm
    }

    func requiresOriginKeepAliveOnIntermediatePosition() -> Bool {
        false
    }

    func tradeLimitVerdict(
        amount _: Balance,
        direction _: AssetConversion.Direction
    ) -> CompoundOperationWrapper<AssetExchangeTradeLimitVerdict> {
        .createWithResult(.withinLimit)
    }

    func usesRouterAccount(inMultiHopRun _: Bool) -> Bool {
        false
    }

    func beginMetaOperation(for amountIn: Balance, amountOut: Balance) throws -> AssetExchangeMetaOperationProtocol {
        ExchangerMetaOperation(
            assetIn: payAsset,
            assetOut: receiveAsset,
            amountIn: amountIn,
            amountOut: amountOut,
            requiresOriginAccountKeepAlive: !depositsOnEvm
        )
    }

    func appendToMetaOperation(
        _: AssetExchangeMetaOperationProtocol,
        amountIn _: Balance,
        amountOut _: Balance
    ) throws -> AssetExchangeMetaOperationProtocol? {
        nil
    }

    func beginOperationPrototype() throws -> AssetExchangeOperationPrototypeProtocol {
        ExchangerOperationPrototype(
            assetIn: payAsset,
            assetOut: receiveAsset,
            executionTimeEstimator: executionTimeEstimator
        )
    }

    func appendToOperationPrototype(
        _: AssetExchangeOperationPrototypeProtocol
    ) throws -> AssetExchangeOperationPrototypeProtocol? {
        nil
    }
}
