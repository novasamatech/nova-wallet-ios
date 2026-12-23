import BigInt
import Foundation
import Operation_iOS

final class EvmTransactionTracker {
    let chainRegistry: ChainRegistryProtocol
    let proxyRouting: EvmRpcProxyRoutingProtocol
    let eventCenter: EventCenterProtocol
    let operationQueue: OperationQueue
    let processingQueue = DispatchQueue(label: "io.novawallet.transaction.tracking.evm")
    let logger: LoggerProtocol

    private var watchersByChain: [ChainModel.Id: NSHashTable<EvmTransactionWatcher>] = [:]

    init(
        chainRegistry: ChainRegistryProtocol,
        proxyRouting: EvmRpcProxyRoutingProtocol,
        eventCenter: EventCenterProtocol,
        operationQueue: OperationQueue,
        logger: LoggerProtocol
    ) {
        self.chainRegistry = chainRegistry
        self.proxyRouting = proxyRouting
        self.eventCenter = eventCenter
        self.operationQueue = operationQueue
        self.logger = logger

        eventCenter.add(observer: self, dispatchIn: processingQueue)
    }
}

// MARK: - ChainTransactionTracking

extension EvmTransactionTracker: ChainTransactionTracking {
    func canTrack(chain: ChainModel) -> Bool {
        chain.isEthereumBased
    }

    func backgroundWindow(for chain: ChainModel) -> TimeInterval {
        EvmTransactionMonitorTiming(chain: chain).waitBudget
    }

    func startWatch(
        for request: TransactionTrackingRequest,
        chain: ChainModel,
        onResult: @escaping (TransactionWatchResult) -> Void
    ) throws -> TransactionWatching {
        switch request.evidence {
        case let .evm(evidence):
            return startWatch(for: request, evidence: evidence, chain: chain, onResult: onResult)
        }
    }
}

extension EvmTransactionTracker {
    func makeQuery(for chainId: ChainModel.Id) -> EvmTransactionWatcher.Query? {
        guard let chain = chainRegistry.getChain(for: chainId) else {
            return nil
        }

        // The pool can replace endpoints on the same engine, so snapshot candidates before lookup.
        let mode = chain.connectionMode
        let proxyURL: URL?
        let usesConfiguredNodes: Bool
        switch mode {
        case let .manual(node):
            proxyURL = nil
            usesConfiguredNodes = node.resolvedConnectionURL(for: chainId) == nil
        case .novaRpc, .autoBalanced:
            proxyURL = proxyRouting.route(for: chainId)?.httpsUrl
            usesConfiguredNodes = mode == .autoBalanced || proxyURL == nil
        }

        let configuredURLs = usesConfiguredNodes ? Set(chain.nodes.map(\.url)) : []

        let connection = chainRegistry.getOneShotConnection(for: chainId)
            ?? chainRegistry.getConnection(for: chainId)

        return connection.map {
            EvmTransactionWatcher.Query(connection: $0, mode: mode, proxyURL: proxyURL, configuredURLs: configuredURLs)
        }
    }

    static func watchedNonce(from nonce: BigUInt?, mode: TransactionTrackingMode) -> BigUInt? {
        guard case let .recovered(rowAge) = mode, rowAge >= Constants.recoveredWatchLimit else {
            return nonce
        }

        return nil
    }
}

// MARK: - Private

private extension EvmTransactionTracker {
    enum Constants {
        static let recoveredWatchLimit: TimeInterval = 24 * 60 * 60
    }

    func startWatch(
        for request: TransactionTrackingRequest,
        evidence: EvmTrackingEvidence,
        chain: ChainModel,
        onResult: @escaping (TransactionWatchResult) -> Void
    ) -> TransactionWatching {
        let watcher = EvmTransactionWatcher(
            makeQuery: { [weak self, chainId = chain.chainId] in
                self?.makeQuery(for: chainId)
            },
            timing: EvmTransactionMonitorTiming(chain: chain),
            processingQueue: processingQueue,
            operationQueue: operationQueue,
            logger: logger
        )

        let transaction = EvmSubmittedTransaction(
            transactionHash: request.key.transactionHash,
            sender: evidence.sender,
            nonce: Self.watchedNonce(from: evidence.nonce, mode: request.mode)
        )

        processingQueue.async { [weak self] in
            self?.addWatcher(watcher, for: chain.chainId)

            switch request.mode {
            case .fresh:
                watcher.start(watching: transaction, deadline: nil, completion: onResult)
            case let .recovered(rowAge):
                watcher.start(
                    watching: transaction,
                    submittedAt: Date().addingTimeInterval(-rowAge),
                    deadline: Constants.recoveredWatchLimit,
                    completion: onResult
                )
            }
        }

        if request.mode.isRecovered {
            watcher.checkNow()
        }

        return watcher
    }

    func addWatcher(_ watcher: EvmTransactionWatcher, for chainId: ChainModel.Id) {
        let watchers = watchersByChain[chainId] ?? NSHashTable.weakObjects()
        watchers.add(watcher)
        watchersByChain[chainId] = watchers
    }
}

// MARK: - EventVisitorProtocol

extension EvmTransactionTracker: EventVisitorProtocol {
    func processEvmNewHead(event: EvmNewHeadReceived) {
        watchersByChain[event.chainId]?.allObjects.forEach { $0.didReceiveHead() }
    }
}

extension EvmTransactionWatcher: TransactionWatching {}
