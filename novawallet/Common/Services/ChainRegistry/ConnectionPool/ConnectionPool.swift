import Foundation
import SubstrateSdk
import Foundation_iOS

extension Notification.Name {
    static let proxyConnectionsDidUpdate = Notification.Name("proxyConnectionsDidUpdate")
}

protocol ConnectionPoolProtocol {
    func setupConnection(for chain: ChainModel) throws -> ChainConnection
    func getConnection(for chainId: ChainModel.Id) -> ChainConnection?
    func subscribe(_ subscriber: ConnectionStateSubscription, chainId: ChainModel.Id)
    func unsubscribe(_ subscriber: ConnectionStateSubscription, chainId: ChainModel.Id)
    func getOneShotConnection(for chain: ChainModel) -> JSONRPCEngine?
    func deactivateConnection(for chainId: ChainModel.Id)
}

protocol ConnectionStateSubscription: AnyObject {
    func didReceive(
        state: WebSocketEngine.State,
        for chainId: ChainModel.Id
    )
    func didSwitchURL(
        _ connection: ChainConnection,
        newURL: URL,
        for chainId: ChainModel.Id
    )
}

extension ConnectionStateSubscription {
    func didSwitchURL(
        _: ChainConnection,
        newURL _: URL,
        for _: ChainModel.Id
    ) {}
}

class ConnectionPool {
    private struct CachedOneShot {
        let connection: OneShotConnection
        var proxyChain: ChainNodeConnectable?

        init(connection: OneShotConnection, chain: ChainModel) {
            self.connection = connection
            proxyChain = EvmRpcProxyChains.pathByChainId[chain.chainId] != nil ? chain : nil
        }
    }

    let connectionFactory: ConnectionFactoryProtocol
    let applicationHandler: ApplicationHandlerProtocol

    private var mutex = NSLock()
    private var isInBackground = false
    private var proxyChains: [ChainModel.Id: ChainModel] = [:]
    private var pausedProxyChains: Set<ChainModel.Id> = []
    private var disconnectedProxyChains: Set<ChainModel.Id> = []
    private var deferredProxyUpdates: Set<ChainModel.Id> = []

    private(set) var connections: [ChainModel.Id: WeakWrapper] = [:]
    private var oneShotConnections: [ChainModel.Id: CachedOneShot] = [:]

    private(set) var stateSubscriptions: [ChainModel.Id: [WeakWrapper]] = [:]

    private func clearUnusedConnections() {
        connections = connections.filter { $0.value.target != nil }
    }

    init(connectionFactory: ConnectionFactoryProtocol, applicationHandler: ApplicationHandlerProtocol) {
        self.connectionFactory = connectionFactory
        self.applicationHandler = applicationHandler

        applicationHandler.delegate = self
    }
}

extension ConnectionPool: ConnectionPoolProtocol {
    func subscribe(_ subscriber: ConnectionStateSubscription, chainId: ChainModel.Id) {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        if let subscribers = stateSubscriptions[chainId], subscribers.contains(where: { $0.target === subscriber }) {
            return
        }

        var subscribers = stateSubscriptions[chainId] ?? []
        subscribers.append(WeakWrapper(target: subscriber))
        stateSubscriptions[chainId] = subscribers

        let connection = activeConnection(for: chainId)

        DispatchQueue.main.async {
            subscriber.didReceive(state: connection?.state ?? .notConnected(url: nil), for: chainId)
        }
    }

    func unsubscribe(_ subscriber: ConnectionStateSubscription, chainId: ChainModel.Id) {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        let subscribers = stateSubscriptions[chainId]
        stateSubscriptions[chainId] = subscribers?.filter { $0.target !== subscriber }
    }

    func setupConnection(for chain: ChainModel) throws -> ChainConnection {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        clearUnusedConnections()

        if let previous = oneShotConnections[chain.chainId]?.proxyChain {
            if previous.connectionMode == chain.connectionMode {
                oneShotConnections[chain.chainId]?.proxyChain = chain
            } else {
                _ = refreshCachedOneShot(for: chain)
            }
        }

        if EvmRpcProxyChains.pathByChainId[chain.chainId] != nil {
            proxyChains[chain.chainId] = chain
            deferredProxyUpdates.remove(chain.chainId)
        }

        let connection: ChainConnection

        if let existingConnection = connections[chain.chainId]?.target as? ChainConnection {
            connection = existingConnection
            guard updateSocket(connection, chain: chain) else {
                throw ConnectionFactoryError.noNodes
            }

            if case .notConnected = connection.state {
                connection.connect()
            }
        } else {
            connection = try connectionFactory.createConnection(for: chain, delegate: self)
            connections[chain.chainId] = WeakWrapper(target: connection)
            pausedProxyChains.remove(chain.chainId)
            disconnectedProxyChains.remove(chain.chainId)
        }

        return connection
    }

    func deactivateConnection(for chainId: ChainModel.Id) {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        let optConnection = connections[chainId]?.target
        if pausedProxyChains.remove(chainId) != nil {
            connections[chainId] = nil
        }
        oneShotConnections[chainId] = nil
        proxyChains[chainId] = nil
        disconnectedProxyChains.remove(chainId)
        deferredProxyUpdates.remove(chainId)

        clearUnusedConnections()

        if let connection = optConnection as? ChainConnection {
            connection.disconnect(true)
        }
    }

    func getConnection(for chainId: ChainModel.Id) -> ChainConnection? {
        mutex.withLock { activeConnection(for: chainId) }
    }

    func getOneShotConnection(for chain: ChainModel) -> JSONRPCEngine? {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        if let connection = refreshCachedOneShot(for: chain) {
            return connection
        }

        if let connection = try? connectionFactory.createOneShotConnection(for: chain) {
            oneShotConnections[chain.chainId] = CachedOneShot(connection: connection, chain: chain)

            return connection
        } else {
            return activeConnection(for: chain.chainId)
        }
    }
}

private extension ConnectionPool {
    func activeConnection(for chainId: ChainModel.Id) -> ChainConnection? {
        guard !pausedProxyChains.contains(chainId) else { return nil }
        return connections[chainId]?.target as? ChainConnection
    }

    func updateSocket(_ connection: ChainConnection, chain: ChainModel) -> Bool {
        guard connectionFactory.updateConnection(connection, chain: chain) else {
            pausedProxyChains.insert(chain.chainId)
            return false
        }

        pausedProxyChains.remove(chain.chainId)
        return true
    }

    func applyDeferredProxyUpdate(for chainId: ChainModel.Id, connection: ChainConnection) -> Bool {
        guard !isInBackground, deferredProxyUpdates.remove(chainId) != nil,
              let chain = proxyChains[chainId] else {
            return !pausedProxyChains.contains(chainId)
        }

        return updateSocket(connection, chain: chain)
    }

    func refreshCachedOneShot(for chain: ChainModel) -> OneShotConnection? {
        guard let cached = oneShotConnections[chain.chainId] else {
            return nil
        }

        if let previous = cached.proxyChain,
           previous.connectionMode != chain.connectionMode,
           case let .manual(node) = chain.connectionMode,
           let scheme = node.getUrl()?.scheme?.lowercased(),
           scheme == "wss" || scheme == "ws" {
            oneShotConnections[chain.chainId] = nil
            return nil
        }

        connectionFactory.updateOneShotConnection(cached.connection, chain: chain)
        oneShotConnections[chain.chainId] = CachedOneShot(connection: cached.connection, chain: chain)
        return cached.connection
    }
}

extension ConnectionPool: EvmRpcProxyRoutingDelegate {
    func evmRpcProxyRoutesDidChange() {
        let shouldNotify = mutex.withLock {
            for cached in oneShotConnections.values {
                guard let chain = cached.proxyChain else { continue }
                if case .manual = chain.connectionMode { continue }

                connectionFactory.updateOneShotConnection(cached.connection, chain: chain)
            }

            for (chainId, chain) in proxyChains {
                let paused = pausedProxyChains.contains(chainId)
                guard !isInBackground,
                      paused || !disconnectedProxyChains.contains(chainId),
                      let connection = connections[chainId]?.target as? ChainConnection else {
                    deferredProxyUpdates.insert(chainId)
                    continue
                }

                if updateSocket(connection, chain: chain), paused {
                    connection.connect()
                }
            }
            return !isInBackground
        }

        if shouldNotify {
            NotificationCenter.default.post(name: .proxyConnectionsDidUpdate, object: self)
        }
    }
}

extension ConnectionPool: WebSocketEngineDelegate {
    func webSocketDidSwitchURL(
        _ connection: AnyObject,
        newUrl: URL
    ) {
        processWebsocketChange(
            connection: connection,
            newState: nil,
            newUrl: newUrl
        )
    }

    func webSocketDidChangeState(
        _ connection: AnyObject,
        from _: WebSocketEngine.State,
        to newState: WebSocketEngine.State
    ) {
        processWebsocketChange(
            connection: connection,
            newState: newState,
            newUrl: nil
        )
    }

    func processWebsocketChange(
        connection: AnyObject,
        newState: WebSocketEngine.State?,
        newUrl: URL?
    ) {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        let allChainIds = connections.keys
        let maybeChainId = allChainIds.first(where: { connections[$0]?.target === connection })

        guard
            let chainId = maybeChainId,
            let chainConnection = connection as? ChainConnection
        else {
            return
        }

        if let newState, proxyChains[chainId] != nil {
            if case .notConnected = newState {
                disconnectedProxyChains.insert(chainId)
            } else if pausedProxyChains.contains(chainId) {
                chainConnection.disconnect(true)
                return
            } else {
                disconnectedProxyChains.remove(chainId)
                guard applyDeferredProxyUpdate(for: chainId, connection: chainConnection) else { return }
            }
        }

        let maybeSubscriptions = stateSubscriptions[chainId]?.compactMap { $0.target as? ConnectionStateSubscription }

        guard let subscriptions = maybeSubscriptions, !subscriptions.isEmpty else {
            return
        }

        DispatchQueue.main.async {
            if let newUrl {
                subscriptions.forEach {
                    $0.didSwitchURL(
                        chainConnection,
                        newURL: newUrl,
                        for: chainId
                    )
                }
            } else if let newState {
                subscriptions.forEach {
                    $0.didReceive(
                        state: newState,
                        for: chainId
                    )
                }
            }
        }
    }
}

extension ConnectionPool: ApplicationHandlerDelegate {
    func didReceiveDidBecomeActive(notification _: Notification) {
        let shouldNotify = mutex.withLock {
            let hadDeferredUpdates = !deferredProxyUpdates.isEmpty
            isInBackground = false

            connections.forEach { chainId, wrapper in
                guard let connection = wrapper.target as? ChainConnection else {
                    return
                }

                if applyDeferredProxyUpdate(for: chainId, connection: connection) {
                    connection.connect()
                }
            }
            return hadDeferredUpdates
        }

        if shouldNotify {
            NotificationCenter.default.post(name: .proxyConnectionsDidUpdate, object: self)
        }
    }

    func didReceiveDidEnterBackground(notification _: Notification) {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        isInBackground = true

        connections.values.forEach { wrapper in
            guard let connection = wrapper.target as? ChainConnection else {
                return
            }

            connection.disconnect(true)
        }
    }
}
