import Foundation
import Operation_iOS

extension AssetsExchangeOperationFactory {
    func createRouteWrapper(
        for args: AssetConversion.QuoteArgs,
        options: AssetExchangeQuoteOptions
    ) -> CompoundOperationWrapper<AssetExchangeRoute?> {
        let onChainWrapper = createRouteOutcomeWrapper(for: args, pathScope: .onChain, options: options)

        let routeWrapper = OperationCombiningService<AssetExchangeRoute?>.compoundNonOptionalWrapper(
            operationQueue: operationQueue
        ) {
            let outcome = try onChainWrapper.targetOperation.extractNoCancellableResultData()

            guard options.scope == .automatic, outcome.everyCandidateCannotFill else {
                return .createWithResult(outcome.route)
            }

            return self.createExchangerRouteWrapper(for: args, options: options)
        }

        routeWrapper.addDependency(wrapper: onChainWrapper)

        return routeWrapper.insertingHead(operations: onChainWrapper.allOperations)
    }
}

private extension AssetsExchangeOperationFactory {
    func createRouteOutcomeWrapper(
        for args: AssetConversion.QuoteArgs,
        pathScope: AssetExchangePathScope,
        options: AssetExchangeQuoteOptions
    ) -> CompoundOperationWrapper<AssetExchangeRouteOutcome> {
        OperationCombiningService<AssetExchangeRouteOutcome>.compoundNonOptionalWrapper(
            operationQueue: operationQueue
        ) {
            let paths = self.graph.fetchPaths(
                from: args.assetIn,
                to: args.assetOut,
                maxTopPaths: self.maxQuotePaths,
                scope: pathScope
            )

            guard !paths.isEmpty else {
                return .createWithResult(.notFound(candidateErrors: []))
            }

            return AssetsExchangeRouteManager(
                possiblePaths: paths,
                pathCostEstimator: self.pathCostEstimator,
                commissionPolicy: self.commissionPolicy,
                quoteOptions: options,
                operationQueue: self.operationQueue,
                logger: self.logger
            ).fetchRouteOutcome(for: args.amount, direction: args.direction)
        }
    }

    func createExchangerRouteWrapper(
        for args: AssetConversion.QuoteArgs,
        options: AssetExchangeQuoteOptions
    ) -> CompoundOperationWrapper<AssetExchangeRoute?> {
        let outcomeWrapper = createRouteOutcomeWrapper(
            for: args,
            pathScope: .exchanger(max: AssetsExchange.maxExchangerQuotePaths),
            options: options
        )

        let mappingOperation = ClosureOperation<AssetExchangeRoute?> {
            let outcome = try outcomeWrapper.targetOperation.extractNoCancellableResultData()

            if let blockingError = outcome.blockingError {
                throw blockingError
            }

            return outcome.route
        }

        mappingOperation.addDependency(outcomeWrapper.targetOperation)

        return outcomeWrapper.insertingTail(operation: mappingOperation)
    }
}

private extension AssetExchangeRouteOutcome {
    var everyCandidateCannotFill: Bool {
        switch self {
        case .found:
            false
        case let .notFound(candidateErrors):
            candidateErrors.allSatisfy { AssetExchangeQuoteFailureKind(error: $0) == .cannotFill }
        }
    }
}
