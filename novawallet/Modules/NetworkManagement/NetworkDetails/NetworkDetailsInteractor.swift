import Foundation
import SubstrateSdk
import Operation_iOS

final class NetworkDetailsInteractor {
    weak var presenter: NetworkDetailsInteractorOutputProtocol?

    private let eventCenter: EventCenterProtocol
    private let chainRegistry: ChainRegistryProtocol
    private let proxyRouting: EvmRpcProxyRoutingProtocol
    private let repository: AnyDataProviderRepository<ChainModel>
    private let monitor: NetworkNodeMonitor
    private let operationQueue: OperationQueue
    private let chainObserver = NSObject()
    private var stateSubscription: Subscription?

    private weak var previousSave: Operation?
    private var activeURL: URL?
    private var lastEditURL: String?
    private var chain: ChainModel
    private var nodes: NetworkDetailsNodes?

    init(
        chain: ChainModel,
        eventCenter: EventCenterProtocol,
        chainRegistry: ChainRegistryProtocol,
        proxyRouting: EvmRpcProxyRoutingProtocol,
        repository: AnyDataProviderRepository<ChainModel>,
        monitor: NetworkNodeMonitor,
        operationQueue: OperationQueue
    ) {
        self.chain = chain
        self.eventCenter = eventCenter
        self.chainRegistry = chainRegistry
        self.proxyRouting = proxyRouting
        self.repository = repository
        self.monitor = monitor
        self.operationQueue = operationQueue
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        chainRegistry.chainsUnsubscribe(chainObserver)
        stopStateSubscription()
        monitor.stop()
    }
}

extension NetworkDetailsInteractor: NetworkDetailsInteractorInputProtocol {
    func setup() {
        monitor.delegate = self

        if EvmRpcProxyChains.pathByChainId[chain.chainId] != nil {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(routesDidChange(_:)),
                name: .evmRpcProxyRoutesDidChange,
                object: nil
            )
        }

        refreshNodes()
        chainRegistry.chainsSubscribe(chainObserver, runningInQueue: .main) { [weak self] changes in
            guard let self,
                  let latest = changes.last(where: { $0.item?.chainId == self.chain.chainId })?.item,
                  latest != chain else {
                return
            }

            chain = latest
            refreshNodes()
        }
    }

    func setNetworkConnection(enabled: Bool) {
        updateChain({ latest in
            latest.updatingSyncMode(for: enabled ? .full : .disabled)
        }, onSuccess: { [eventCenter, chainId = chain.chainId] in
            eventCenter.notify(with: NetworkEnabledChanged(chainId: chainId, enabled: enabled))
        })
    }

    func setAutoBalance(enabled: Bool) {
        if let stateSubscription, !stateSubscription.hasReceivedState {
            stateSubscription.pendingAutoOff = !enabled
            if !enabled { return }
        }

        if enabled {
            updateChain({ latest in
                guard latest.syncMode.enabled() else { return nil }

                return latest.updatingConnectionMode(for: .autoBalanced)
            }, onSuccess: { [weak self] in
                self?.refreshSelection()
            })
        } else if let selected = nodes?.selectedNode {
            pin(selected, switchingOffAuto: true)
        } else {
            refreshSelection()
        }
    }

    func selectNode(_ node: ChainNodeModel) {
        guard nodes?.canSelect(node) == true else { return }

        stateSubscription?.pendingAutoOff = false
        pin(node, switchingOffAuto: false)
    }

    func deleteNode(_ node: ChainNodeModel) {
        updateChain { latest in
            guard let target = latest.nodes.first(where: { $0.url == node.url && $0.source == node.source }) else {
                return nil
            }

            let updated = latest.removing(node: target)
            if case let .manual(pin) = latest.connectionMode, pin.url == target.url {
                return updated.updatingConnectionMode(for: .autoBalanced)
            }

            return updated
        }
    }

    func deleteNetwork() {
        updateChain({ _ in nil }, deleting: [chain.chainId], onSuccess: { [weak self] in
            self?.presenter?.didDeleteNetwork()
        })
    }
}

extension NetworkDetailsInteractor: NetworkNodeMonitorDelegate {
    func didReceive(_ state: NetworkNodeConnectionState, for node: ChainNodeModel) {
        presenter?.didReceive(state, for: node)
    }
}

private extension NetworkDetailsInteractor {
    final class Subscription: ConnectionStateSubscription {
        weak var interactor: NetworkDetailsInteractor?
        private(set) var hasReceivedState = false
        var pendingAutoOff = false

        func didReceive(state: WebSocketEngine.State, for chainId: ChainModel.Id) {
            guard let interactor, interactor.stateSubscription === self,
                  interactor.chain.chainId == chainId else { return }

            hasReceivedState = true

            interactor.activeURL = switch state {
            case let .connected(url), let .connecting(url), let .waitingReconnection(url):
                url
            case let .notConnected(url):
                url
            }

            interactor.refreshSelection()

            if pendingAutoOff {
                pendingAutoOff = false
                interactor.setAutoBalance(enabled: false)
            }
        }
    }

    func stopStateSubscription() {
        guard let subscription = stateSubscription else { return }

        stateSubscription = nil
        activeURL = nil
        chainRegistry.unsubscribeChainState(subscription, chainId: chain.chainId)
    }

    @objc func routesDidChange(_: Notification) {
        refreshNodes()
    }

    func refreshNodes() {
        if !chain.syncMode.enabled() {
            stopStateSubscription()
        } else if stateSubscription == nil {
            let subscription = Subscription()
            subscription.interactor = self
            stateSubscription = subscription
            chainRegistry.subscribeChainState(subscription, chainId: chain.chainId)
        }

        let snapshot = refreshSelection()
        monitor.update(
            chain: chain,
            nodes: snapshot.monitorableNodes,
            novaURL: snapshot.novaNode?.getUrl(for: chain.chainId)
        )
    }

    @discardableResult
    func refreshSelection() -> NetworkDetailsNodes {
        let snapshot = NetworkDetailsNodes(
            chain: chain,
            novaNode: proxyRouting.route(for: chain.chainId)?.node,
            activeURL: activeURL,
            lastEditURL: lastEditURL
        )
        if let editNode = snapshot.editNode {
            lastEditURL = editNode.url
        }
        nodes = snapshot
        presenter?.didReceive(chain, nodes: snapshot)
        return snapshot
    }

    func pin(_ node: ChainNodeModel, switchingOffAuto: Bool) {
        let selectingNova = node == nodes?.novaNode
        let displayedURL = node.getUrl(for: chain.chainId)
        updateChain({ [proxyRouting] latest in
            guard !switchingOffAuto || latest.connectionMode == .autoBalanced else { return nil }

            let current = NetworkDetailsNodes(
                chain: latest,
                novaNode: proxyRouting.route(for: latest.chainId)?.node,
                activeURL: displayedURL
            )
            guard selectingNova == (node == current.novaNode),
                  let mode = current.connectionMode(for: node) else {
                return nil
            }

            return latest.updatingConnectionMode(for: mode)
        }, onSuccess: { [weak self] in
            if switchingOffAuto {
                self?.refreshSelection()
            }
        })
    }

    func updateChain(
        _ transform: @escaping (ChainModel) -> ChainModel?,
        deleting ids: [ChainModel.Id] = [],
        onSuccess: (() -> Void)? = nil
    ) {
        let fetch = repository.fetchOperation(by: chain.chainId, options: .init())
        if let previousSave, !previousSave.isFinished {
            fetch.addDependency(previousSave)
            fetch.completionBlock = { [weak fetch, weak previousSave] in
                if let previousSave {
                    fetch?.removeDependency(previousSave)
                }
            }
        }

        let save = repository.saveOperation(
            {
                guard let latest = try fetch.extractNoCancellableResultData() else {
                    throw CommonError.dataCorruption
                }

                guard let updated = transform(latest) else { return [] }

                return [updated]
            },
            { ids }
        )
        save.addDependency(fetch)
        previousSave = save

        execute(
            wrapper: CompoundOperationWrapper(targetOperation: save, dependencies: [fetch]),
            inOperationQueue: operationQueue,
            runningCallbackIn: .main
        ) { [weak self] result in
            switch result {
            case .success:
                onSuccess?()
            case .failure:
                self?.presenter?.didReceive(CommonError.dataCorruption)
            }
        }
    }
}
