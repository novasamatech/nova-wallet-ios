import Foundation
import Operation_iOS

protocol AssetsExchangeServiceProtocol: ApplicationServiceProtocol {
    func subscribeUpdates(for target: AnyObject, notifyingIn queue: DispatchQueue, closure: @escaping () -> Void)
    func unsubscribeUpdates(for target: AnyObject)
    func retryFailedExchanges()

    func fetchAssetsInWrapper(given assetOutId: ChainAssetId?) -> CompoundOperationWrapper<Set<ChainAssetId>>
    func fetchAssetsOutWrapper(given assetInId: ChainAssetId?) -> CompoundOperationWrapper<Set<ChainAssetId>>

    func fetchQuoteWrapper(
        for args: AssetConversion.QuoteArgs,
        scope: AssetExchangeQuoteScope
    ) -> CompoundOperationWrapper<AssetExchangeQuote>
    func estimateFee(for args: AssetExchangeFeeArgs) -> CompoundOperationWrapper<AssetExchangeFee>
    func canPayFee(in asset: ChainAsset) -> CompoundOperationWrapper<Bool>

    func submit(
        using estimation: AssetExchangeFee,
        networkFee: Balance?,
        runSwapRecordId: UUID?,
        notifyingIn queue: DispatchQueue,
        progressClosure: @escaping AssetExchangeExecutionProgressClosure
    ) -> CompoundOperationWrapper<AssetExchangeExecutionOutcome>

    func submitSingleOperationWrapper(
        using estimation: AssetExchangeFee
    ) -> CompoundOperationWrapper<ExtrinsicSubmittedModel>

    func subscribeRequoteService(
        for target: AnyObject,
        ignoreIfAlreadyAdded: Bool,
        notifyingIn queue: DispatchQueue,
        closure: @escaping () -> Void
    )

    func throttleRequoteService()
}

enum AssetsExchangeServiceError: Error {
    case noRoute
}

final class AssetsExchangeService {
    let exchangesStateMediator: AssetsExchangeStateManaging
    let graphProvider: AssetsExchangeGraphProviding
    let feeSupportProvider: AssetsExchangeFeeSupportProviding
    let pathCostEstimator: AssetsExchangePathCostEstimating
    let commissionPolicy: AssetExchangeCommissionPolicyProtocol
    let operationQueue: OperationQueue
    let logger: LoggerProtocol

    init(
        graphProvider: AssetsExchangeGraphProviding,
        feeSupportProvider: AssetsExchangeFeeSupportProviding,
        exchangesStateMediator: AssetsExchangeStateManaging,
        pathCostEstimator: AssetsExchangePathCostEstimating,
        commissionPolicy: AssetExchangeCommissionPolicyProtocol,
        operationQueue: OperationQueue,
        logger: LoggerProtocol
    ) {
        self.graphProvider = graphProvider
        self.feeSupportProvider = feeSupportProvider
        self.exchangesStateMediator = exchangesStateMediator
        self.pathCostEstimator = pathCostEstimator
        self.commissionPolicy = commissionPolicy
        self.operationQueue = operationQueue
        self.logger = logger
    }

    private func prepareWrapper<T>(
        for factoryClosure: @escaping (AssetsExchangeOperationFactoryProtocol) -> CompoundOperationWrapper<T>
    ) -> CompoundOperationWrapper<T> {
        let graphWrapper = graphProvider.asyncWaitGraphWrapper()

        let targetWrapper = OperationCombiningService<T>.compoundNonOptionalWrapper(
            operationQueue: operationQueue
        ) {
            let graph = try graphWrapper.targetOperation.extractNoCancellableResultData()

            let operationFactory = AssetsExchangeOperationFactory(
                graph: graph,
                pathCostEstimator: self.pathCostEstimator,
                commissionPolicy: self.commissionPolicy,
                operationQueue: self.operationQueue,
                logger: self.logger
            )

            return factoryClosure(operationFactory)
        }

        targetWrapper.addDependency(wrapper: graphWrapper)

        return targetWrapper.insertingHead(operations: graphWrapper.allOperations)
    }
}

extension AssetsExchangeService: AssetsExchangeServiceProtocol {
    func setup() {
        graphProvider.setup()
        feeSupportProvider.setup()
    }

    func throttle() {
        graphProvider.throttle()
        feeSupportProvider.throttle()
    }

    func subscribeUpdates(for target: AnyObject, notifyingIn queue: DispatchQueue, closure: @escaping () -> Void) {
        graphProvider.retryFailedExchanges()
        graphProvider.subscribeGraph(
            target,
            notifyingIn: queue
        ) { _ in
            closure()
        }
    }

    func retryFailedExchanges() {
        graphProvider.retryFailedExchanges()
    }

    func unsubscribeUpdates(for target: AnyObject) {
        graphProvider.unsubscribeGraph(target)
    }

    func fetchReachibilityWrapper() -> CompoundOperationWrapper<AssetsExchageGraphReachabilityProtocol> {
        let graphWrapper = graphProvider.asyncWaitGraphWrapper()

        let directionsOperation = ClosureOperation<AssetsExchageGraphReachabilityProtocol> {
            let graph = try graphWrapper.targetOperation.extractNoCancellableResultData()
            return graph.fetchReachability()
        }

        directionsOperation.addDependency(graphWrapper.targetOperation)

        return graphWrapper.insertingTail(operation: directionsOperation)
    }

    func fetchAssetsInWrapper(
        given assetOutId: ChainAssetId?
    ) -> CompoundOperationWrapper<Set<ChainAssetId>> {
        let graphWrapper = graphProvider.asyncWaitGraphWrapper()

        let directionsOperation = ClosureOperation<Set<ChainAssetId>> {
            let graph = try graphWrapper.targetOperation.extractNoCancellableResultData()
            if assetOutId == nil, let failure = graph.routeLoadFailure {
                throw failure
            }

            return graph.fetchAssetsIn(given: assetOutId)
        }

        directionsOperation.addDependency(graphWrapper.targetOperation)

        return graphWrapper.insertingTail(operation: directionsOperation)
    }

    func fetchAssetsOutWrapper(given assetInId: ChainAssetId?) -> CompoundOperationWrapper<Set<ChainAssetId>> {
        let graphWrapper = graphProvider.asyncWaitGraphWrapper()

        let directionsOperation = ClosureOperation<Set<ChainAssetId>> {
            let graph = try graphWrapper.targetOperation.extractNoCancellableResultData()
            if assetInId == nil, let failure = graph.routeLoadFailure {
                throw failure
            }

            return graph.fetchAssetsOut(given: assetInId)
        }

        directionsOperation.addDependency(graphWrapper.targetOperation)

        return graphWrapper.insertingTail(operation: directionsOperation)
    }

    func fetchQuoteWrapper(
        for args: AssetConversion.QuoteArgs,
        scope: AssetExchangeQuoteScope
    ) -> CompoundOperationWrapper<AssetExchangeQuote> {
        prepareWrapper { operationFactory in
            operationFactory.createQuoteWrapper(args: args, scope: scope)
        }
    }

    func estimateFee(for args: AssetExchangeFeeArgs) -> CompoundOperationWrapper<AssetExchangeFee> {
        prepareWrapper { $0.createFeeWrapper(for: args) }
    }

    func submit(
        using estimation: AssetExchangeFee,
        networkFee: Balance?,
        runSwapRecordId: UUID?,
        notifyingIn queue: DispatchQueue,
        progressClosure: @escaping AssetExchangeExecutionProgressClosure
    ) -> CompoundOperationWrapper<AssetExchangeExecutionOutcome> {
        prepareWrapper {
            $0.createExecutionWrapper(
                for: estimation,
                networkFee: networkFee,
                runSwapRecordId: runSwapRecordId,
                notifyingIn: queue,
                progressClosure: progressClosure
            )
        }
    }

    func submitSingleOperationWrapper(
        using estimation: AssetExchangeFee
    ) -> CompoundOperationWrapper<ExtrinsicSubmittedModel> {
        prepareWrapper {
            $0.createSingleOperationSubmitWrapper(for: estimation)
        }
    }

    func subscribeRequoteService(
        for target: AnyObject,
        ignoreIfAlreadyAdded: Bool,
        notifyingIn queue: DispatchQueue,
        closure: @escaping () -> Void
    ) {
        exchangesStateMediator.subscribeStateChanges(
            target,
            ignoreIfAlreadyAdded: ignoreIfAlreadyAdded,
            notifyingIn: queue,
            closure: closure
        )
    }

    func throttleRequoteService() {
        exchangesStateMediator.throttleStateServicesSynchroniously()
    }

    func canPayFee(in asset: ChainAsset) -> CompoundOperationWrapper<Bool> {
        guard !asset.isUtilityAsset else {
            return CompoundOperationWrapper.createWithResult(true)
        }

        let operation = AsyncClosureOperation<Bool>(operationClosure: { completionClosure in
            self.feeSupportProvider.fetchCurrentState(in: .global()) { state in
                let isFeeSupported = state?.canPayFee(inNonNative: asset.chainAssetId) ?? false
                completionClosure(.success(isFeeSupported))
            }
        })

        return CompoundOperationWrapper(targetOperation: operation)
    }
}
