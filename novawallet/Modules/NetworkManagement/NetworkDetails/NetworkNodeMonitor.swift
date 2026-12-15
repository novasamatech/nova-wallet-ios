import Foundation
import SubstrateSdk
import Operation_iOS

enum NetworkNodeConnectionState: Equatable {
    case connecting
    case disconnected
    case pinged(Int)
    case unknown
}

protocol NetworkNodeMonitorDelegate: AnyObject {
    func didReceive(_ state: NetworkNodeConnectionState, for node: ChainNodeModel)
}

private final class NodeProbe {
    let connection: ChainConnection
    let ping = CancellableCallStore()
    let isNova: Bool
    var node: ChainNodeModel

    init(connection: ChainConnection, node: ChainNodeModel, isNova: Bool) {
        self.connection = connection
        self.node = node
        self.isNova = isNova
    }

    deinit {
        ping.cancel()
        NodePingOperation.queue.async { [connection] in
            connection.disconnect(true)
        }
    }
}

final class NetworkNodeMonitor {
    weak var delegate: NetworkNodeMonitorDelegate?

    private let connectionFactory: ConnectionFactoryProtocol
    private let nodePingOperationFactory: NodePingOperationFactoryProtocol
    private let operationQueue: OperationQueue

    private var chain: ChainModel?
    private var probes: [URL: NodeProbe] = [:]

    init(
        connectionFactory: ConnectionFactoryProtocol,
        nodePingOperationFactory: NodePingOperationFactoryProtocol,
        operationQueue: OperationQueue
    ) {
        self.connectionFactory = connectionFactory
        self.nodePingOperationFactory = nodePingOperationFactory
        self.operationQueue = operationQueue
    }

    func update(chain: ChainModel, nodes: [URL: ChainNodeModel], novaURL: URL?) {
        if self.chain?.chainId != chain.chainId {
            stop()
        }

        self.chain = chain

        // A late Nova route can replace a direct socket at the same URL.
        probes = probes.filter { url, probe in
            nodes[url] != nil && probe.isNova == (url == novaURL)
        }

        for (url, node) in nodes {
            if let probe = probes[url] {
                probe.node = node
            } else if let connection = try? connectionFactory.createConnection(
                for: node,
                chain: chain,
                delegate: self
            ) {
                probes[url] = NodeProbe(connection: connection, node: node, isNova: url == novaURL)
            }
        }
    }

    func stop() {
        probes.removeAll()
        chain = nil
    }
}

// MARK: WebSocketEngineDelegate

extension NetworkNodeMonitor: WebSocketEngineDelegate {
    func webSocketDidSwitchURL(_: AnyObject, newUrl _: URL) {}

    func webSocketDidChangeState(
        _ connection: AnyObject,
        from oldState: WebSocketEngine.State,
        to newState: WebSocketEngine.State
    ) {
        guard oldState != newState else { return }

        DispatchQueue.main.async { [weak self] in
            guard
                let self,
                let connection = connection as? ChainConnection,
                let url = connection.urls.first,
                let probe = probes[url],
                probe.connection === connection,
                let chain
            else {
                return
            }

            probe.ping.cancel()

            switch newState {
            case .connecting, .waitingReconnection:
                delegate?.didReceive(.connecting, for: probe.node)
            case .notConnected:
                delegate?.didReceive(.disconnected, for: probe.node)
            case .connected:
                measurePing(for: probe, url: url, chain: chain)
            }
        }
    }
}

// MARK: Private

private extension NetworkNodeMonitor {
    func measurePing(for probe: NodeProbe, url: URL, chain: ChainModel) {
        let wrapper = nodePingOperationFactory.createWrapper(for: chain, connection: probe.connection)

        executeCancellable(
            wrapper: wrapper,
            inOperationQueue: operationQueue,
            backingCallIn: probe.ping,
            runningCallbackIn: .main
        ) { [weak self, weak probe] result in
            guard let self, let probe, probes[url] === probe else { return }

            switch result {
            case let .success(ping):
                delegate?.didReceive(.pinged(ping), for: probe.node)
            case .failure:
                delegate?.didReceive(.unknown, for: probe.node)
            }
        }
    }
}
