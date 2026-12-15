import Foundation
import Foundation_iOS
import NovaAuth
import Operation_iOS

extension Notification.Name {
    static let evmRpcProxyRoutesDidChange = Notification.Name("evmRpcProxyRoutesDidChange")
}

struct EvmRpcProxyRoute {
    let socketRequest: NovaAuthRequest
    let socketClient: NovaAuthSocketClientProtocol
    let httpsUrl: URL
    let wssUrl: URL

    init(
        context: NovaAuthContext,
        socketClient: NovaAuthSocketClientProtocol,
        path: String
    ) throws {
        guard var components = URLComponents(string: context.origin.value + path),
              let httpsUrl = components.url else {
            throw NovaAuthError.invalidConfiguration
        }

        components.scheme = "wss"

        guard let wssUrl = components.url else {
            throw NovaAuthError.invalidConfiguration
        }

        self.socketClient = socketClient
        self.httpsUrl = httpsUrl
        self.wssUrl = wssUrl
        socketRequest = try NovaAuthRequest(
            context: context,
            method: .get,
            path: path,
            queryItems: [],
            body: nil,
            contentType: nil,
            intent: .background
        )
    }

    var node: ChainNodeModel {
        ChainNodeModel(
            url: wssUrl.absoluteString,
            name: "Nova RPC",
            order: Int16.min,
            features: nil,
            source: .remote
        )
    }
}

protocol EvmRpcProxyRoutingDelegate: AnyObject {
    func evmRpcProxyRoutesDidChange()
}

protocol EvmRpcProxyRoutingProtocol: AnyObject {
    func route(for chainId: ChainModel.Id) -> EvmRpcProxyRoute?
}

final class EvmRpcProxyRouting: EvmRpcProxyRoutingProtocol, ApplicationHandlerDelegate {
    weak var delegate: EvmRpcProxyRoutingDelegate?

    private let authProvider: NovaAuthProvidingProtocol
    private let applicationHandler: ApplicationHandlerProtocol
    private let operationQueue: OperationQueue
    private let logger: LoggerProtocol

    @Atomic(defaultValue: [:])
    private var routes: [ChainModel.Id: EvmRpcProxyRoute]

    private var isResolving = false
    private var isDisabled = false

    init(
        authProvider: NovaAuthProvidingProtocol,
        applicationHandler: ApplicationHandlerProtocol,
        operationQueue: OperationQueue,
        logger: LoggerProtocol
    ) {
        self.authProvider = authProvider
        self.applicationHandler = applicationHandler
        self.operationQueue = operationQueue
        self.logger = logger
    }

    func setup() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            applicationHandler.delegate = self
            resolveRoutes()
        }
    }

    func didReceiveDidBecomeActive(notification _: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.resolveRoutes()
        }
    }

    func route(for chainId: ChainModel.Id) -> EvmRpcProxyRoute? {
        routes[chainId]
    }
}

private extension EvmRpcProxyRouting {
    func resolveRoutes() {
        guard !isResolving, !isDisabled, routes.isEmpty else { return }
        isResolving = true

        execute(
            wrapper: authProvider.createEndpointWrapper(),
            inOperationQueue: operationQueue,
            runningCallbackIn: .main
        ) { [weak self] result in
            self?.handleResolution(result)
        }
    }

    func handleResolution(_ result: Result<NovaAuthEndpoint, Error>) {
        isResolving = false

        do {
            let endpoint = try result.get()

            guard let socketClient = endpoint.client as? NovaAuthSocketClientProtocol else {
                isDisabled = true
                logger.warning("EVM RPC proxy routing disabled because NovaAuth has no socket client")
                return
            }

            let resolvedRoutes = try EvmRpcProxyChains.pathByChainId.mapValues { path in
                try EvmRpcProxyRoute(context: endpoint.context, socketClient: socketClient, path: path)
            }

            EvmRpcProxyURLProtocol.install(endpoint: endpoint, operationQueue: operationQueue)
            routes = resolvedRoutes
            logger.info("EVM RPC proxy routes installed")
            delegate?.evmRpcProxyRoutesDidChange()
            NotificationCenter.default.post(name: .evmRpcProxyRoutesDidChange, object: self)
        } catch NovaAuthError.unsupported {
            isDisabled = true
            logger.info("EVM RPC proxy routing disabled because NovaAuth is unsupported")
        } catch {
            logger.warning("EVM RPC proxy route resolution failed: \(error)")
        }
    }
}
