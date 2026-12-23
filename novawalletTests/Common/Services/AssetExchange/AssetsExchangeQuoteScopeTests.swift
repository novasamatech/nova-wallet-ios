import XCTest
import Operation_iOS
@testable import novawallet

final class AssetsExchangeQuoteScopeTests: XCTestCase {
    func testPickerRetriesExhaustedProvidersAndKeepsPartialRoutes() throws {
        let queue = OperationQueue()
        let registry = MockChainRegistryProtocol().applyDefault(for: [CommissionTestFixtures.chain])
        let estimator = MockAssetsExchangePathCostEstimator()
        func makeProvider() -> PickerExchangeProvider {
            PickerExchangeProvider(
                chainRegistry: registry,
                pathCostEstimator: estimator,
                operationQueue: queue,
                syncQueue: .main,
                logger: Logger.shared
            )
        }

        let provider = makeProvider()
        let delayed = makeProvider()
        let dependencies = PickerGraphDependencies()
        let graph = AssetsExchangeGraphProvider(
            selectedWallet: AccountGenerator.generateMetaAccount(),
            chainRegistry: registry,
            supportedExchangeProviders: [provider, delayed],
            feeSupportProvider: dependencies,
            suffiencyProvider: AssetExchangeSufficiencyProvider(),
            delayedCallExecProvider: dependencies,
            operationQueue: queue,
            logger: Logger.shared
        )
        let service = AssetsExchangeService(
            graphProvider: graph,
            feeSupportProvider: dependencies,
            exchangesStateMediator: AssetsExchangeStateMediator(),
            pathCostEstimator: estimator,
            commissionPolicy: AssetExchangeNoCommissionPolicy(),
            operationQueue: queue,
            logger: Logger.shared
        )

        let pending = expectation(description: "Provider pending through initial load and automatic retry")
        pending.expectedFulfillmentCount = 3
        let partial = expectation(description: "Delayed provider supplied a route")
        let exhausted = expectation(description: "Last working route withdrawn")
        let retried = expectation(description: "Manual retry failed")
        let recovered = expectation(description: "One exchange recovered")
        var hasPartialRoute = false
        var firstFailure: AssetExchangeRouteLoadFailure?
        graph.subscribeGraph(self, notifyingIn: .main) { snapshot in
            guard let snapshot else { return }
            if let failure = snapshot.routeLoadFailure {
                XCTAssertTrue(hasPartialRoute)
                if let firstFailure {
                    XCTAssertFalse(firstFailure === failure)
                    retried.fulfill()
                } else {
                    firstFailure = failure
                    exhausted.fulfill()
                }
            } else if !snapshot.fetchAssetsIn(given: nil).isEmpty {
                if hasPartialRoute {
                    recovered.fulfill()
                } else {
                    hasPartialRoute = true
                    partial.fulfill()
                }
            } else if !hasPartialRoute {
                pending.fulfill()
            }
        }
        service.setup()
        defer { service.throttle() }

        DispatchQueue.main.async {
            provider.updateState(with: [PickerExchange(failures: 3), PickerExchange(failures: 4)])
        }
        wait(for: [pending], timeout: 5)
        delayed.updateState(with: [PickerExchange(failures: 0)])
        wait(for: [partial], timeout: 2)
        delayed.updateState(with: [])
        wait(for: [exhausted], timeout: 2)
        for wrapper in [service.fetchAssetsInWrapper(given: nil), service.fetchAssetsOutWrapper(given: nil)] {
            queue.addOperations(wrapper.allOperations, waitUntilFinished: true)
            XCTAssertThrowsError(try wrapper.targetOperation.extractNoCancellableResultData()) { error in
                XCTAssertTrue((error as? AssetExchangeRouteLoadFailure)?.cause.isSwapTransportFailure == true)
            }
        }

        service.retryFailedExchanges()
        wait(for: [retried], timeout: 2)
        service.retryFailedExchanges()
        wait(for: [recovered], timeout: 2)
        let wrapper = service.fetchAssetsOutWrapper(given: nil)
        queue.addOperations(wrapper.allOperations, waitUntilFinished: true)
        XCTAssertEqual(try wrapper.targetOperation.extractNoCancellableResultData(), [CommissionTestFixtures.asset(1)])
    }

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

private final class PickerExchangeProvider: AssetsExchangeBaseProvider {
    override func performSetup() {}

    override func performThrottle() {}
}

private final class PickerExchange: AssetsExchangeProtocol {
    private var failures: Int

    init(failures: Int) {
        self.failures = failures
    }

    func availableDirectSwapConnections() -> CompoundOperationWrapper<[any AssetExchangableGraphEdge]> {
        guard failures == 0 else {
            failures -= 1
            return .createWithError(URLError(.timedOut))
        }

        return .createWithResult([StubAssetExchangeEdge(
            origin: CommissionTestFixtures.asset(0),
            destination: CommissionTestFixtures.asset(1),
            type: .hydraSwap,
            chain: CommissionTestFixtures.chain
        )])
    }
}

private struct PickerGraphDependencies: AssetsExchangeFeeSupportProviding, WalletDelayedExecutionProviding {
    func setup() {}
    func throttle() {}
    func unsubscribe(_: AnyObject) {}
    func getCurrentState() -> WalletDelayedExecVerifing { WalletDelayedExecVerifier(allWallets: [:]) }
    func subscribeFeeSupport(
        _: AnyObject, notifyingIn _: DispatchQueue, onChange _: @escaping (AssetExchangeFeeSupporting?) -> Void
    ) {}
    func subscribeDelayedExecVerifier(
        _: AnyObject, notifyingIn _: DispatchQueue, onChange _: @escaping (WalletDelayedExecVerifing) -> Void
    ) {}
    func fetchCurrentState(in _: DispatchQueue, completionClosure _: @escaping (AssetExchangeFeeSupporting?) -> Void) {}
}
