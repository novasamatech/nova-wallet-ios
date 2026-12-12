import Foundation
import Operation_iOS

final class ExchangerAssetsExchangeProvider: AssetsExchangeBaseProvider {
    let availability: ExchangerAvailabilityProtocol
    let gate: ExchangerCatalogueGate

    private let createExecutionContext: (AssetExchangeGraphProxy) -> ExchangerExecutionContext
    private lazy var executionContext = createExecutionContext(graphProxy)
    private lazy var executionTimeEstimator = AssetExchangeTimeEstimator(chainRegistry: chainRegistry)

    private var availabilityState = ExchangerAvailabilityState(region: .none, catalogue: nil)
    private var chains: [ChainModel.Id: ChainModel] = [:]
    private var publishedPairs: Set<ExchangerPair> = []

    init(
        availability: ExchangerAvailabilityProtocol,
        chainRegistry: ChainRegistryProtocol,
        pathCostEstimator: AssetsExchangePathCostEstimating,
        operationQueue: OperationQueue,
        syncQueue: DispatchQueue = DispatchQueue(label: "io.novawallet.exchangerprovider.\(UUID().uuidString)"),
        logger: LoggerProtocol,
        createExecutionContext: @escaping (AssetExchangeGraphProxy) -> ExchangerExecutionContext
    ) {
        self.availability = availability
        gate = ExchangerCatalogueGate(logger: logger)
        self.createExecutionContext = createExecutionContext

        super.init(
            chainRegistry: chainRegistry,
            pathCostEstimator: pathCostEstimator,
            operationQueue: operationQueue,
            syncQueue: syncQueue,
            logger: logger
        )
    }

    override func performSetup() {
        availability.subscribe(self, notifyingIn: syncQueue) { [weak self] state in
            self?.availabilityState = state
            self?.updateExchanges()
        }

        chainRegistry.chainsSubscribe(
            self,
            runningInQueue: syncQueue,
            filterStrategy: .enabledChains
        ) { [weak self] changes in
            self?.apply(chainChanges: changes)
            self?.updateExchanges()
        }
    }

    override func performThrottle() {
        availability.unsubscribe(self)
        chainRegistry.chainsUnsubscribe(self)
    }
}

// MARK: Private

private extension ExchangerAssetsExchangeProvider {
    func apply(chainChanges: [DataProviderChange<ChainModel>]) {
        chains = chainChanges.reduce(into: chains) { accum, change in
            switch change {
            case let .insert(newItem), let .update(newItem):
                accum[newItem.chainId] = newItem
            case let .delete(deletedIdentifier):
                accum[deletedIdentifier] = nil
            }
        }
    }

    func deriveTargetAssets() -> [ChainAssetId: ExchangerAdmittedAsset] {
        guard availabilityState.region == .available, let catalogue = availabilityState.catalogue else {
            return [:]
        }

        return gate.admittedAssets(in: catalogue, chains: chains)
    }

    func updateExchanges() {
        let targetAssets = deriveTargetAssets()
        let pairs = gate.admittedPairs(in: targetAssets)

        guard pairs != publishedPairs else {
            return
        }

        publishedPairs = pairs

        let edges: [ExchangerExchangeEdge] = pairs.compactMap { pair in
            guard let payAsset = targetAssets[pair.pay], let receiveAsset = targetAssets[pair.receive] else {
                return nil
            }

            return ExchangerExchangeEdge(
                payAsset: payAsset.chainAsset,
                receiveAsset: receiveAsset.chainAsset,
                executionTimeEstimator: executionTimeEstimator,
                executionContext: executionContext
            )
        }

        logger.debug("Exchanger edges published: \(edges.count)")

        updateState(with: edges.isEmpty ? [] : [ExchangerAssetsExchange(edges: edges)])
    }
}
