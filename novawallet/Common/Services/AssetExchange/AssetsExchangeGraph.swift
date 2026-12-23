import Foundation

typealias AssetsExchangeGraphModel = GraphModel<ChainAssetId, AnyAssetExchangeEdge>

enum AssetExchangePathScope: Equatable {
    case onChain
    case exchanger(max: Int)
}

final class AssetExchangeRouteLoadFailure: Error {
    let cause: Error

    init(cause: Error) {
        self.cause = cause
    }
}

protocol AssetsExchangeGraphProtocol: AnyObject {
    var hasExchangerEdges: Bool { get }
    var onChainRecoveryId: UUID? { get }
    var routeLoadFailure: AssetExchangeRouteLoadFailure? { get }

    func fetchPaths(
        from assetIn: ChainAssetId,
        to assetOut: ChainAssetId,
        maxTopPaths: Int,
        scope: AssetExchangePathScope
    ) -> [AssetExchangeGraphPath]

    func fetchReachability() -> AssetsExchageGraphReachabilityProtocol
    func exchangerOrigins(for destination: ChainAssetId) -> Set<ChainAssetId>
    func excludesXcmRoute(from origin: ChainAssetId, to destination: ChainAssetId) -> Bool

    func fetchAssetsIn(given assetOutId: ChainAssetId?) -> Set<ChainAssetId>
    func fetchAssetsOut(given assetInId: ChainAssetId?) -> Set<ChainAssetId>
}

final class AssetsExchangeGraph {
    typealias Filter = AnyGraphEdgeFilter<AnyAssetExchangeEdge>

    let model: AssetsExchangeGraphModel
    let onChainFilter: Filter
    let fullFilter: Filter
    let hasExchangerEdges: Bool
    private(set) var onChainRecoveryId: UUID?
    private(set) var routeLoadFailure: AssetExchangeRouteLoadFailure?

    private var xcmTransfers: [ChainAssetId: Set<ChainAssetId>]?
    private var cachedReachability: AssetsExchageGraphReachabilityProtocol?

    init(model: AssetsExchangeGraphModel, onChainFilter: Filter, fullFilter: Filter) {
        self.model = model
        self.onChainFilter = onChainFilter
        self.fullFilter = fullFilter

        hasExchangerEdges = model.connections.values.contains { edges in
            edges.contains { $0.type == .exchanger }
        }
    }

    convenience init(
        model: AssetsExchangeGraphModel,
        pathFilter: AssetExchangePathFilter,
        xcmTransfers: [ChainAssetId: Set<ChainAssetId>]? = nil,
        onChainRecoveryId: UUID? = nil,
        routeLoadFailure: AssetExchangeRouteLoadFailure? = nil
    ) {
        let swapEdgeChainIds = Self.collectSwapEdgeChainIds(in: model)

        self.init(
            model: model,
            onChainFilter: Filter(
                filter: ExchangerPathFilter(
                    inner: pathFilter,
                    includesExchanger: false,
                    swapEdgeChainIds: swapEdgeChainIds
                )
            ),
            fullFilter: Filter(
                filter: ExchangerPathFilter(
                    inner: pathFilter,
                    includesExchanger: true,
                    swapEdgeChainIds: swapEdgeChainIds
                )
            )
        )

        self.xcmTransfers = xcmTransfers
        self.onChainRecoveryId = onChainRecoveryId
        self.routeLoadFailure = routeLoadFailure
    }
}

private extension AssetsExchangeGraph {
    static func collectSwapEdgeChainIds(in model: AssetsExchangeGraphModel) -> Set<ChainModel.Id> {
        model.connections.values.reduce(into: Set<ChainModel.Id>()) { accum, edges in
            edges
                .filter { $0.type == .assetHubSwap || $0.type == .hydraSwap }
                .forEach { accum.insert($0.origin.chainId) }
        }
    }

    func fetchExchangerPaths(
        from assetIn: ChainAssetId,
        to assetOut: ChainAssetId,
        maxTopPaths: Int,
        maxExchangerPaths: Int
    ) -> [AssetExchangeGraphPath] {
        guard hasExchangerEdges else {
            return []
        }

        let filter = Filter { [fullFilter] edge, predecessor in
            (edge.type == .exchanger || edge.destination != assetOut) &&
                fullFilter.shouldVisit(edge: edge, predecessor: predecessor)
        }

        let paths = model.calculateShortestPath(from: assetIn, nodeEnd: assetOut, topN: maxTopPaths, filter: filter)

        return Array(
            paths
                .filter { path in path.filter { $0.type == .exchanger }.count == 1 }
                .prefix(maxExchangerPaths)
        )
    }

    func fetchReachabilityFromGraph() -> AssetsExchageGraphReachabilityProtocol {
        let allNodes = model.connections.keys

        let mapping = allNodes.reduce(into: [ChainAssetId: Set<ChainAssetId>]()) { accum, assetIn in
            accum[assetIn] = model.calculateReachableNodes(for: assetIn, filter: fullFilter)
        }

        return AssetsExchageGraphReachability(mapping: mapping)
    }

    func fetchIfNeededAndCacheReachability() -> AssetsExchageGraphReachabilityProtocol {
        if let cachedReachability { return cachedReachability }

        let reachability = fetchReachabilityFromGraph()

        cachedReachability = reachability

        return reachability
    }
}

extension AssetsExchangeGraph: AssetsExchangeGraphProtocol {
    func fetchPaths(
        from assetIn: ChainAssetId,
        to assetOut: ChainAssetId,
        maxTopPaths: Int,
        scope: AssetExchangePathScope
    ) -> [AssetExchangeGraphPath] {
        switch scope {
        case .onChain:
            model.calculateShortestPath(from: assetIn, nodeEnd: assetOut, topN: maxTopPaths, filter: onChainFilter)
        case let .exchanger(maxExchangerPaths):
            fetchExchangerPaths(
                from: assetIn,
                to: assetOut,
                maxTopPaths: maxTopPaths,
                maxExchangerPaths: maxExchangerPaths
            )
        }
    }

    func fetchReachability() -> AssetsExchageGraphReachabilityProtocol {
        fetchIfNeededAndCacheReachability()
    }

    func exchangerOrigins(for destination: ChainAssetId) -> Set<ChainAssetId> {
        model.connections.reduce(into: Set<ChainAssetId>()) { result, entry in
            if entry.value.contains(where: { $0.type == .exchanger && $0.destination == destination }) {
                result.insert(entry.key)
            }
        }
    }

    func excludesXcmRoute(from origin: ChainAssetId, to destination: ChainAssetId) -> Bool {
        guard origin.chainId != destination.chainId, let xcmTransfers, xcmTransfers[origin] != nil else {
            return false
        }

        let connections = xcmTransfers.reduce(into: [ChainModel.Id: Set<ChainModel.Id>]()) { result, entry in
            var targets = entry.value
            if entry.key.chainId != origin.chainId, let edges = model.connections[entry.key] {
                let firstHopOnly = edges.filter {
                    $0.type == .crossChain && $0.requiresOriginKeepAliveOnIntermediatePosition()
                }
                targets.subtract(firstHopOnly.map(\.destination))
            }

            result[entry.key.chainId, default: []].formUnion(targets.map(\.chainId))
        }
        let graph = GraphModelFactory.createFromConnections([connections])

        return !graph.calculateReachableNodes(for: origin.chainId, filter: .allEdges()).contains(destination.chainId)
    }

    func fetchAssetsIn(given assetOutId: ChainAssetId?) -> Set<ChainAssetId> {
        let allNodes = model.connections.keys

        guard let assetOutId else {
            return Set(allNodes)
        }

        let reachability = fetchIfNeededAndCacheReachability()

        return reachability.getAssetsIn(for: assetOutId)
    }

    func fetchAssetsOut(given assetInId: ChainAssetId?) -> Set<ChainAssetId> {
        if let assetInId {
            return model.calculateReachableNodes(for: assetInId, filter: fullFilter)
        } else {
            let allDestinations = model.connections.values.flatMap { edges in
                edges.map(\.destination)
            }

            return Set(allDestinations)
        }
    }
}
