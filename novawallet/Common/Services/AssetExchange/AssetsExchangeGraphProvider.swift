import Foundation
import Operation_iOS

final class AssetsExchangeGraphProvider {
    let selectedWallet: MetaAccountModel
    let chainRegistry: ChainRegistryProtocol
    let feeSupportProvider: AssetsExchangeFeeSupportProviding
    let suffiencyProvider: AssetExchangeSufficiencyProviding
    let supportedExchangeProviders: [AssetsExchangeProviding]
    let delayedCallExecProvider: WalletDelayedExecutionProviding
    let operationQueue: OperationQueue
    let logger: LoggerProtocol

    private let syncQueue: DispatchQueue
    private var activeSubscription: UUID?
    private var edgesRequestPerProvider: [Int: CancellableCallStore]
    private var loadingProviders = Set<Int>()
    private var pendingRetries: [Int: PendingRetry] = [:]
    private var xcmTransfers: [ChainAssetId: Set<ChainAssetId>]?
    private var graphPerProvider: [Int: AssetsExchangeGraphModel] = [:]
    private var observableState: Observable<NotEqualWrapper<AssetsExchangeGraphProtocol?>> = .init(
        state: .init(value: nil)
    )

    private var feeSupporting: AssetExchangeFeeSupporting?

    init(
        selectedWallet: MetaAccountModel,
        chainRegistry: ChainRegistryProtocol,
        supportedExchangeProviders: [AssetsExchangeProviding],
        feeSupportProvider: AssetsExchangeFeeSupportProviding,
        suffiencyProvider: AssetExchangeSufficiencyProviding,
        delayedCallExecProvider: WalletDelayedExecutionProviding,
        operationQueue: OperationQueue,
        logger: LoggerProtocol
    ) {
        self.selectedWallet = selectedWallet
        self.chainRegistry = chainRegistry
        self.supportedExchangeProviders = supportedExchangeProviders
        self.feeSupportProvider = feeSupportProvider
        self.suffiencyProvider = suffiencyProvider
        self.delayedCallExecProvider = delayedCallExecProvider
        self.operationQueue = operationQueue
        self.logger = logger

        edgesRequestPerProvider = supportedExchangeProviders.enumerated().reduce(into: [:]) {
            $0[$1.offset] = CancellableCallStore()
        }

        syncQueue = DispatchQueue(label: "io.novawallet.exchangegraphprovider.\(UUID().uuidString)")
    }
}

private extension AssetsExchangeGraphProvider {
    struct GraphUpdate {
        let graph: AssetsExchangeGraphModel
        let failures: [ExchangeFailure]
    }

    struct ExchangeFailure {
        let exchange: AssetsExchangeProtocol
        let failure: AssetExchangeRouteLoadFailure
    }

    struct PendingRetry {
        static let delay: TimeInterval = 2

        let failures: [ExchangeFailure]
        let timer: Debouncer?
    }

    func clearCurrentRequests() {
        edgesRequestPerProvider.values.forEach { $0.cancel() }
        pendingRetries.values.forEach { $0.timer?.cancel() }
        pendingRetries.removeAll()
        loadingProviders.removeAll()
    }

    func createGraphWrapper(
        _ exchanges: [AssetsExchangeProtocol],
        providerIndex: Int
    ) -> CompoundOperationWrapper<GraphUpdate> {
        let edgeWrappers = exchanges.map { $0.availableDirectSwapConnections() }

        let graphOperation = ClosureOperation<GraphUpdate> { [logger] in
            var edges: [AnyAssetExchangeEdge] = []
            var failures: [ExchangeFailure] = []

            for (exchange, wrapper) in zip(exchanges, edgeWrappers) {
                do {
                    let connections = try wrapper.targetOperation.extractNoCancellableResultData()
                    edges.append(contentsOf: connections.map { AnyAssetExchangeEdge($0) })
                } catch {
                    logger.warning("Provider \(providerIndex) failed to load edges for \(type(of: exchange)): \(error)")
                    failures.append(ExchangeFailure(exchange: exchange, failure: .init(cause: error)))
                }
            }

            return GraphUpdate(graph: GraphModelFactory.createFromEdges(edges), failures: failures)
        }

        edgeWrappers.forEach { graphOperation.addDependency($0.targetOperation) }
        let dependencies = edgeWrappers.flatMap(\.allOperations)

        return CompoundOperationWrapper(targetOperation: graphOperation, dependencies: dependencies)
    }

    func receiveExchanges(_ exchanges: [AssetsExchangeProtocol]?, providerIndex: Int) {
        if let exchanges, !exchanges.isEmpty {
            updateExchanges(exchanges, providerIndex: providerIndex)
            return
        }

        edgesRequestPerProvider[providerIndex]?.cancel()
        loadingProviders.remove(providerIndex)
        pendingRetries.removeValue(forKey: providerIndex)?.timer?.cancel()
        let previous = graphPerProvider[providerIndex]
        graphPerProvider[providerIndex] = exchanges.map { _ in AssetsExchangeGraphModel(connections: [:]) }

        let graph = observableState.state.value
        if graph == nil || previous?.connections.isEmpty == false || graph?.routeLoadFailure !== routeLoadFailure() {
            rebuildGraph()
        }
    }

    func updateExchanges(_ exchanges: [AssetsExchangeProtocol], providerIndex: Int, isRetry: Bool = false) {
        guard let cancellableStore = edgesRequestPerProvider[providerIndex] else {
            return
        }

        loadingProviders.insert(providerIndex)
        pendingRetries.removeValue(forKey: providerIndex)?.timer?.cancel()
        cancellableStore.cancel()

        let transfers = (exchanges.first as? CrosschainAssetsExchange)?.host.xcmTransfers.getAllTransfers()

        executeCancellable(
            wrapper: createGraphWrapper(exchanges, providerIndex: providerIndex),
            inOperationQueue: operationQueue,
            backingCallIn: cancellableStore,
            runningCallbackIn: syncQueue
        ) { [weak self] result in
            guard let self else {
                return
            }

            loadingProviders.remove(providerIndex)

            switch result {
            case let .success(update):
                if !update.failures.isEmpty {
                    let timer = isRetry ? nil : Debouncer(delay: PendingRetry.delay, queue: syncQueue)
                    pendingRetries[providerIndex] = PendingRetry(failures: update.failures, timer: timer)
                    timer?.debounce { [weak self] in
                        self?.retryFailedExchanges(for: providerIndex)
                    }
                }

                if isRetry, let previous = graphPerProvider[providerIndex] {
                    if
                        update.graph.connections.isEmpty,
                        graphPerProvider.values.contains(where: { !$0.connections.isEmpty }) {
                        return
                    }

                    graphPerProvider[providerIndex] = previous.merging(with: update.graph)
                } else {
                    graphPerProvider[providerIndex] = update.graph
                }

                if let transfers {
                    xcmTransfers = transfers
                }

                logger.debug("Did receive graph for provider \(providerIndex).")
                let recoveredOnChain = isRetry && update.graph.connections.values.contains { edges in
                    edges.contains { $0.type != .exchanger }
                }
                rebuildGraph(onChainRecoveryId: recoveredOnChain ? UUID() : nil)
            case let .failure(error):
                logger.error("Did receive error (provider index \(providerIndex)): \(error).")
            }
        }
    }

    func retryFailedExchanges(for providerIndex: Int) {
        guard let retry = pendingRetries[providerIndex] else { return }

        updateExchanges(retry.failures.map(\.exchange), providerIndex: providerIndex, isRetry: true)
    }

    // Empty graphs are valid during setup and while a provider still has an automatic retry.
    func routeLoadFailure() -> AssetExchangeRouteLoadFailure? {
        guard
            graphPerProvider.values.allSatisfy({ $0.connections.isEmpty }),
            graphPerProvider.count == supportedExchangeProviders.count,
            loadingProviders.isEmpty,
            pendingRetries.values.allSatisfy({ $0.timer == nil }) else {
            return nil
        }

        let failures = pendingRetries.sorted { $0.key < $1.key }.flatMap { $0.value.failures.map(\.failure) }
        return failures.first { $0.cause.isSwapTransportFailure } ?? failures.first
    }

    func rebuildGraph(onChainRecoveryId: UUID? = nil) {
        let graphModel: AssetsExchangeGraphModel = graphPerProvider.values.reduce(
            AssetsExchangeGraphModel(connections: [:])
        ) { currentGraph, nextGraph in
            currentGraph.merging(with: nextGraph)
        }

        let filter = AssetExchangePathFilter(
            selectedWallet: selectedWallet,
            chainRegistry: chainRegistry,
            sufficiencyProvider: suffiencyProvider,
            feeSupport: feeSupporting ?? CompoundAssetExchangeFeeSupport(supporters: []),
            delayedCallExecVerifier: delayedCallExecProvider.getCurrentState()
        )

        let graph = AssetsExchangeGraph(
            model: graphModel,
            pathFilter: filter,
            xcmTransfers: xcmTransfers,
            onChainRecoveryId: onChainRecoveryId,
            routeLoadFailure: routeLoadFailure()
        )

        supportedExchangeProviders.forEach { $0.inject(graph: graph) }

        observableState.state = .init(value: graph)
    }
}

extension AssetsExchangeGraphProvider: AssetsExchangeGraphProviding {
    func setup() {
        let subscription = UUID()
        syncQueue.async {
            self.clearCurrentRequests()
            self.graphPerProvider.removeAll()
            self.xcmTransfers = nil
            if self.observableState.state.value != nil {
                self.observableState.state = .init(value: nil)
            }
            self.activeSubscription = subscription
        }

        supportedExchangeProviders.enumerated().forEach { index, provider in
            provider.setup()

            provider.subscribeExchanges(
                self,
                notifyingIn: syncQueue
            ) { [weak self] exchanges in
                guard let self, activeSubscription == subscription else { return }
                receiveExchanges(exchanges, providerIndex: index)
            }
        }

        feeSupportProvider.setup()

        feeSupportProvider.subscribeFeeSupport(
            self,
            notifyingIn: syncQueue
        ) { [weak self] newState in
            guard let self, activeSubscription == subscription else { return }
            feeSupporting = newState
            rebuildGraph()
        }

        delayedCallExecProvider.setup()

        delayedCallExecProvider.subscribeDelayedExecVerifier(
            self,
            notifyingIn: syncQueue
        ) { [weak self] _ in
            guard let self, activeSubscription == subscription else { return }
            rebuildGraph()
        }
    }

    func throttle() {
        syncQueue.async {
            self.activeSubscription = nil
            self.clearCurrentRequests()
        }

        supportedExchangeProviders.forEach { provider in
            provider.unsubscribeExchanges(self)
            provider.throttle()
        }

        feeSupportProvider.unsubscribe(self)

        delayedCallExecProvider.unsubscribe(self)
    }

    func retryFailedExchanges() {
        syncQueue.async { [weak self] in
            guard let self else { return }
            for (index, retry) in pendingRetries where retry.timer == nil {
                retryFailedExchanges(for: index)
            }

            if observableState.state.value?.routeLoadFailure != nil {
                rebuildGraph()
            }
        }
    }

    func subscribeGraph(
        _ target: AnyObject,
        notifyingIn queue: DispatchQueue,
        onChange: @escaping (AssetsExchangeGraphProtocol?) -> Void
    ) {
        syncQueue.async { [weak self] in
            self?.observableState.addObserver(
                with: target,
                sendStateOnSubscription: true,
                queue: queue
            ) { _, newState in
                onChange(newState.value)
            }
        }
    }

    func unsubscribeGraph(_ target: AnyObject) {
        syncQueue.async { [weak self] in
            self?.observableState.removeObserver(by: target)
        }
    }
}
