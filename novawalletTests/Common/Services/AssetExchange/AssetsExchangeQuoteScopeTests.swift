import XCTest
@testable import novawallet

final class AssetsExchangeQuoteScopeTests: XCTestCase {
    func testLastLegAdmitsExchangerOnlyAsTheFinalEdge() {
        let edges = [
            createEdge(from: 1, to: 0, type: .hydraSwap),
            createEdge(from: 0, to: 2, type: .exchanger),
            createEdge(from: 2, to: 3, type: .hydraSwap)
        ]

        let graph = createGraph(edges: edges)
        let reachable = graph.fetchAssetsOut(given: CommissionTestFixtures.asset(1))

        XCTAssertEqual(fetchPathTypes(in: graph, to: 2), [[.hydraSwap, .exchanger]])
        XCTAssertEqual(fetchPathTypes(in: graph, to: 3), [])
        XCTAssertEqual(reachable, [CommissionTestFixtures.asset(0), CommissionTestFixtures.asset(2)])
        XCTAssertEqual(fetchPathTypes(in: graph, to: 0, scope: .onChain), [[.hydraSwap]])
        XCTAssertEqual(fetchPathTypes(in: graph, to: 2, scope: .onChain), [])
    }

    func testPalletAssetsOriginHoldsExchangerEdgeAfterAPredecessor() {
        let chain = CommissionTestFixtures.chain.addingOrUpdating(asset: createSufficientPalletAsset(0))
        let edges = [
            createEdge(from: 1, to: 0, type: .hydraSwap),
            createEdge(from: 0, to: 2, type: .exchanger)
        ]

        let graph = createGraph(edges: edges, chain: chain)

        XCTAssertEqual(fetchPathTypes(in: graph, from: 1, to: 2), [])
        XCTAssertEqual(fetchPathTypes(in: graph, from: 0, to: 2), [[.exchanger]])
    }
}

private extension AssetsExchangeQuoteScopeTests {
    func createSufficientPalletAsset(_ assetId: AssetModel.Id) -> AssetModel {
        AssetModel(
            assetId: assetId,
            icon: nil,
            name: nil,
            symbol: "USDT",
            precision: 6,
            priceId: nil,
            stakings: nil,
            type: AssetType.statemine.rawValue,
            typeExtras: .dictionaryValue(["isSufficient": .boolValue(true)]),
            buyProviders: nil,
            sellProviders: nil,
            source: .remote
        )
    }

    func createEdge(
        from origin: AssetModel.Id = 0,
        to destination: AssetModel.Id = 1,
        type: AssetExchangeEdgeType,
        quoteClosure: @escaping (Balance, AssetConversion.Direction) throws -> Balance = { amount, _ in amount }
    ) -> AnyAssetExchangeEdge {
        AnyAssetExchangeEdge(
            StubAssetExchangeEdge(
                origin: CommissionTestFixtures.asset(origin),
                destination: CommissionTestFixtures.asset(destination),
                type: type,
                chain: CommissionTestFixtures.chain,
                quoteClosure: quoteClosure
            )
        )
    }

    func fetchPathTypes(
        in graph: AssetsExchangeGraph,
        from origin: AssetModel.Id = 1,
        to destination: AssetModel.Id,
        scope: AssetExchangePathScope = .exchanger(max: AssetsExchange.maxExchangerQuotePaths)
    ) -> [[AssetExchangeEdgeType]] {
        graph.fetchPaths(
            from: CommissionTestFixtures.asset(origin),
            to: CommissionTestFixtures.asset(destination),
            maxTopPaths: AssetsExchange.maxQuotePaths,
            scope: scope
        ).map { path in path.map(\.type) }
    }

    func createGraph(
        edges: [AnyAssetExchangeEdge],
        chain: ChainModel = CommissionTestFixtures.chain
    ) -> AssetsExchangeGraph {
        let pathFilter = AssetExchangePathFilter(
            selectedWallet: AccountGenerator.generateMetaAccount(),
            chainRegistry: MockChainRegistryProtocol().applyDefault(for: [chain]),
            sufficiencyProvider: AssetExchangeSufficiencyProvider(),
            feeSupport: AssetExchangeFeeSupport(supportedAssets: [CommissionTestFixtures.asset(2)]),
            delayedCallExecVerifier: WalletDelayedExecVerifier(allWallets: [:])
        )

        return AssetsExchangeGraph(
            model: GraphModelFactory.createFromEdges(edges),
            pathFilter: pathFilter
        )
    }
}
