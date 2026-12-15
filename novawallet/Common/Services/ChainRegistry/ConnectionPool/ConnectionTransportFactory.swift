import Foundation
import SubstrateSdk
import Starscream

final class ConnectionTransportFactory: WebSocketConnectionFactoryProtocol {
    private let chainId: ChainModel.Id
    private let proxyRouting: EvmRpcProxyRoutingProtocol?
    private let operationQueue: OperationQueue

    init(chainId: ChainModel.Id, proxyRouting: EvmRpcProxyRoutingProtocol?, operationQueue: OperationQueue) {
        self.chainId = chainId
        self.proxyRouting = proxyRouting
        self.operationQueue = operationQueue
    }

    public func createConnection(
        for url: URL,
        processingQueue: DispatchQueue,
        connectionTimeout: TimeInterval
    ) -> WebSocketConnectionProtocol {
        let request = URLRequest(url: url, timeoutInterval: connectionTimeout)

        let engine: Engine

        if let route = proxyRouting?.route(for: chainId), url == route.wssUrl {
            engine = EvmRpcProxySocketEngine(
                context: route.context,
                client: route.socketClient,
                path: route.path,
                operationQueue: operationQueue
            )
        } else {
            engine = WSEngine(
                transport: TCPTransport(),
                certPinner: FoundationSecurity(),
                compressionHandler: nil
            )
        }

        let connection = WebSocket(request: request, engine: engine)
        connection.callbackQueue = processingQueue

        return connection
    }
}
