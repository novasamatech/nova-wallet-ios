import XCTest
@testable import novawallet
import Keystore_iOS

final class AssetsExchangeTests: XCTestCase {
    func testFindPath() {
        let params = buildCommonParams()

        guard
            let dotPolkadot = params.chainRegistry.getChain(for: KnowChainId.polkadot)?.utilityChainAsset(),
            let usdtAssetHubId = params.chainRegistry.getChain(
                for: KnowChainId.polkadotAssetHub
            )?.chainAssetForSymbol("USDT")?.chainAssetId else {
            XCTFail("No chain or asset")
            return
        }

        guard
            let amountIn = Decimal(1000).toSubstrateAmount(
                precision: dotPolkadot.assetDisplayInfo.assetPrecision
            ) else {
            XCTFail("Can't convert amount")
            return
        }

        do {
            let quoteArgs = AssetConversion.QuoteArgs(
                assetIn: dotPolkadot.chainAssetId,
                assetOut: usdtAssetHubId,
                amount: amountIn,
                direction: .sell
            )

            guard let route = try findRoute(quoteArgs: quoteArgs, params: params) else {
                XCTFail("Route not found")
                return
            }

            let routeDescription = AssetsExchangeGraphDescription.getDescriptionForPath(
                edges: route.items.map(\.edge),
                chainRegistry: params.chainRegistry
            )

            params.logger.info("Route: \(routeDescription)")
            params.logger.info("Quote: \(String(route.quote))")
        } catch {
            XCTFail("Quote error: \(error)")
        }
    }

    func testFindAvailablePairs() {
        let params = buildCommonParams()

        guard
            let polkadotUtilityAsset = params.chainRegistry.getChain(for: KnowChainId.polkadot)?.utilityChainAssetId(),
            let hydraUtilityAsset = params.chainRegistry.getChain(for: KnowChainId.hydra)?.utilityChainAssetId(),
            let assetHubUtilityAsset = params.chainRegistry.getChain(
                for: KnowChainId.polkadotAssetHub
            )?.utilityChainAssetId() else {
            XCTFail("No chain or asset")
            return
        }

        let graph = createGraph(for: params)

        measure {
            guard let reachability = graph?.fetchReachability() else {
                XCTFail("No graph")
                return
            }

            XCTAssert(!reachability.getAllAssetIn().isEmpty)
            XCTAssert(!reachability.getAllAssetOut().isEmpty)
            XCTAssert(!reachability.getAssetsIn(for: assetHubUtilityAsset).isEmpty)
            XCTAssert(!reachability.getAssetsOut(for: polkadotUtilityAsset).isEmpty)
            XCTAssert(!reachability.getAssetsIn(for: hydraUtilityAsset).isEmpty)
        }
    }

    func testFindAllAssetIn() {
        let params = buildCommonParams()

        let graph = createGraph(for: params)

        measure {
            guard let assetsIn = graph?.fetchAssetsIn(given: nil) else {
                XCTFail("No graph")
                return
            }

            XCTAssert(!assetsIn.isEmpty)
        }
    }

    func testFindAssetsOutGivenIn() {
        let params = buildCommonParams()

        guard
            let polkadotUtilityAsset = params.chainRegistry.getChain(
                for: KnowChainId.polkadot
            )?.utilityChainAssetId() else {
            XCTFail("No chain or asset")
            return
        }

        let graph = createGraph(for: params)

        measure {
            guard let assetsIn = graph?.fetchAssetsOut(given: polkadotUtilityAsset) else {
                XCTFail("No graph")
                return
            }

            XCTAssert(!assetsIn.isEmpty)
        }
    }

    func testAssetsInGivenOut() {
        let params = buildCommonParams()

        guard
            let hydraUtilityAsset = params.chainRegistry.getChain(for: KnowChainId.hydra)?.utilityChainAssetId(),
            let assetHubUtilityAsset = params.chainRegistry.getChain(
                for: KnowChainId.polkadotAssetHub
            )?.utilityChainAssetId() else {
            XCTFail("No chain or asset")
            return
        }

        let graph = createGraph(for: params)

        measure {
            guard let assetInHydration = graph?.fetchAssetsIn(given: hydraUtilityAsset) else {
                XCTFail("No graph")
                return
            }

            guard let assetInAH = graph?.fetchAssetsIn(given: assetHubUtilityAsset) else {
                XCTFail("No graph")
                return
            }

            XCTAssert(!assetInAH.isEmpty)
            XCTAssert(!assetInHydration.isEmpty)
        }
    }

    func testNoRoute() {
        let params = buildCommonParams()

        guard
            let polkadotUtilityAsset = params.chainRegistry.getChain(for: KnowChainId.polkadot)?.utilityChainAssetId(),
            let kusamaUtilityAsset = params.chainRegistry.getChain(for: KnowChainId.kusama)?.utilityChainAssetId() else {
            XCTFail("No chain or asset")
            return
        }

        guard let graph = createGraph(for: params) else {
            XCTFail("No graph")
            return
        }

        measure {
            let route = graph.fetchPaths(from: kusamaUtilityAsset, to: polkadotUtilityAsset, maxTopPaths: 1, scope: .onChain)

            XCTAssert(route.isEmpty, "Unexpected route found")
        }
    }

    func testMeasureRouteSearch() {
        let params = buildCommonParams()

        guard
            let polkadotUtilityAsset = params.chainRegistry.getChain(for: KnowChainId.polkadot)?.utilityChainAssetId(),
            let ibtcInterlayAsset = params.chainRegistry.getChain(
                for: "bf88efe70e9e0e916416e8bed61f2b45717f517d7f3523e33c7b001e5ffcbc72"
            )?.chainAssetForSymbol("iBTC")?.chainAssetId else {
            XCTFail("No chain or asset")
            return
        }

        guard let graph = createGraph(for: params) else {
            XCTFail("No graph")
            return
        }

        measure {
            let route = graph.fetchPaths(from: polkadotUtilityAsset, to: ibtcInterlayAsset, maxTopPaths: 1, scope: .onChain)
            XCTAssert(!route.isEmpty, "No routes founds")
        }
    }

    func testMeasureMultiRouteSearch() {
        let params = buildCommonParams()

        guard
            let polkadotUtilityAsset = params.chainRegistry.getChain(for: KnowChainId.polkadot)?.utilityChainAssetId(),
            let ibtcInterlayAsset = params.chainRegistry.getChain(
                for: "bf88efe70e9e0e916416e8bed61f2b45717f517d7f3523e33c7b001e5ffcbc72"
            )?.chainAssetForSymbol("iBTC")?.chainAssetId else {
            XCTFail("No chain or asset")
            return
        }

        guard let graph = createGraph(for: params) else {
            XCTFail("No graph")
            return
        }

        measure {
            let route = graph.fetchPaths(from: polkadotUtilityAsset, to: ibtcInterlayAsset, maxTopPaths: 4, scope: .onChain)
            XCTAssert(!route.isEmpty, "No routes founds")
        }
    }

    func testRouteUSDTAHDOTPolkadot() throws {
        let params = buildCommonParams()

        let pahChain = try params.chainRegistry.getChainOrError(for: KnowChainId.polkadotAssetHub)
        let dotChain = try params.chainRegistry.getChainOrError(for: KnowChainId.polkadot)

        let usdtAH = try pahChain.chainAssetForSymbolOrError("USDT").chainAssetId
        let dotPolkadot = try dotChain.chainAssetForSymbolOrError("DOT").chainAssetId

        guard let graph = createGraph(for: params) else {
            XCTFail("No graph")
            return
        }

        let route = graph.fetchPaths(from: usdtAH, to: dotPolkadot, maxTopPaths: 10, scope: .onChain)
        for path in route {
            let pathDescription = AssetsExchangeGraphDescription.getDescriptionForPath(
                edges: path,
                chainRegistry: params.chainRegistry
            )

            Logger.shared.info("Route: \(pathDescription)")
        }
    }

    func testRouteUSDTDOTHydration() throws {
        let params = buildCommonParams()

        let hydrationChain = try params.chainRegistry.getChainOrError(for: KnowChainId.hydra)

        let usdt = try hydrationChain.chainAssetForSymbolOrError("USDT").chainAssetId
        let dot = try hydrationChain.chainAssetForSymbolOrError("DOT").chainAssetId

        guard let graph = createGraph(for: params) else {
            XCTFail("No graph")
            return
        }

        let route = graph.fetchPaths(from: usdt, to: dot, maxTopPaths: 10, scope: .onChain)
        for path in route {
            let pathDescription = AssetsExchangeGraphDescription.getDescriptionForPath(
                edges: path,
                chainRegistry: params.chainRegistry
            )

            Logger.shared.info("Route: \(pathDescription)")
        }
    }

    func testRoutesUSDCDOTHydrationNeverReenterPool() throws {
        let params = buildCommonParams()

        let hydrationChain = try params.chainRegistry.getChainOrError(for: KnowChainId.hydra)

        let usdc = try hydrationChain.chainAssetForSymbolOrError("USDC").chainAssetId
        let dot = try hydrationChain.chainAssetForSymbolOrError("DOT").chainAssetId

        guard let graph = createGraph(for: params) else {
            XCTFail("No graph")
            return
        }

        let paths = graph.fetchPaths(from: usdc, to: dot, maxTopPaths: 10, scope: .onChain)

        XCTAssertFalse(paths.isEmpty)

        for path in paths {
            let pathDescription = AssetsExchangeGraphDescription.getDescriptionForPath(
                edges: path,
                chainRegistry: params.chainRegistry
            )

            Logger.shared.info("Route: \(pathDescription)")

            let reentersPool = zip(path, path.dropFirst()).contains { predecessor, edge in
                edge.poolId != nil && edge.poolId == predecessor.poolId
            }

            XCTAssertFalse(reentersPool, "Route re-enters a pool: \(pathDescription)")
        }
    }

    func testRouteUSDTAHDOTAH() throws {
        let params = buildCommonParams()

        let pahChain = try params.chainRegistry.getChainOrError(for: KnowChainId.polkadotAssetHub)

        let usdtAH = try pahChain.chainAssetForSymbolOrError("USDT").chainAssetId
        let dotAH = try pahChain.chainAssetForSymbolOrError("DOT").chainAssetId

        guard let graph = createGraph(for: params) else {
            XCTFail("No graph")
            return
        }

        let route = graph.fetchPaths(from: usdtAH, to: dotAH, maxTopPaths: 4, scope: .onChain)
        for path in route {
            let pathDescription = AssetsExchangeGraphDescription.getDescriptionForPath(
                edges: path,
                chainRegistry: params.chainRegistry
            )

            Logger.shared.info("Route: \(pathDescription)")
        }
    }

    func testRouteDOTUSDTHydration() throws {
        let params = buildCommonParams()

        let pahChain = try params.chainRegistry.getChainOrError(for: KnowChainId.hydra)

        let dot = try pahChain.chainAssetForSymbolOrError("DOT").chainAssetId
        let usdt = try pahChain.chainAssetForSymbolOrError("USDT").chainAssetId

        guard let graph = createGraph(for: params) else {
            XCTFail("No graph")
            return
        }

        let route = graph.fetchPaths(from: dot, to: usdt, maxTopPaths: 10, scope: .onChain)
        for path in route {
            let pathDescription = AssetsExchangeGraphDescription.getDescriptionForPath(
                edges: path,
                chainRegistry: params.chainRegistry
            )

            Logger.shared.info("Route: \(pathDescription)")
        }
    }

    func testRouteGDOTDOTPolkadot() throws {
        let params = buildCommonParams()

        let polkadot = try params.chainRegistry.getChainOrError(for: KnowChainId.polkadot)
        let hydration = try params.chainRegistry.getChainOrError(for: KnowChainId.hydra)

        let gdotHydraion = try hydration.chainAssetForSymbolOrError("GDOT").chainAssetId
        let dotPolkadot = try polkadot.chainAssetForSymbolOrError("DOT").chainAssetId

        guard let graph = createGraph(for: params) else {
            XCTFail("No graph")
            return
        }

        let route = graph.fetchPaths(from: gdotHydraion, to: dotPolkadot, maxTopPaths: 4, scope: .onChain)
        for path in route {
            let pathDescription = AssetsExchangeGraphDescription.getDescriptionForPath(
                edges: path,
                chainRegistry: params.chainRegistry
            )

            Logger.shared.info("Route: \(pathDescription)")
        }
    }

    func testRouteDOTHOLLARPolkadot() throws {
        let params = buildCommonParams()

        let polkadot = try params.chainRegistry.getChainOrError(for: KnowChainId.polkadotAssetHub)
        let hydration = try params.chainRegistry.getChainOrError(for: KnowChainId.hydra)

        let hollarHydraion = try hydration.chainAssetForSymbolOrError("HOLLAR").chainAssetId
        let dotPolkadot = try polkadot.chainAssetForSymbolOrError("DOT").chainAssetId

        guard let graph = createGraph(for: params) else {
            XCTFail("No graph")
            return
        }

        let route = graph.fetchPaths(from: dotPolkadot, to: hollarHydraion, maxTopPaths: 4, scope: .onChain)
        for path in route {
            let pathDescription = AssetsExchangeGraphDescription.getDescriptionForPath(
                edges: path,
                chainRegistry: params.chainRegistry
            )

            Logger.shared.info("Route: \(pathDescription)")
        }
    }

    func testRouteETHSnowbridgeTRACHydration() throws {
        let params = buildCommonParams()

        let assetHub = try params.chainRegistry.getChainOrError(for: KnowChainId.polkadotAssetHub)
        let hydration = try params.chainRegistry.getChainOrError(for: KnowChainId.hydra)

        let ethAssetHub = try assetHub.chainAssetForSymbolOrError("ETH-Snowbridge").chainAssetId
        let ethHydration = try hydration.chainAssetForSymbolOrError("ETH-Snowbridge").chainAssetId
        let tracHydration = try hydration.chainAssetForSymbolOrError("TRAC").chainAssetId

        guard let graph = createGraph(for: params) else {
            XCTFail("No graph")
            return
        }

        let paths = graph.fetchPaths(from: ethAssetHub, to: tracHydration, maxTopPaths: 10, scope: .onChain)

        for path in paths {
            let pathDescription = AssetsExchangeGraphDescription.getDescriptionForPath(
                edges: path,
                chainRegistry: params.chainRegistry
            )

            Logger.shared.info("Route: \(pathDescription)")
        }

        let bridgesEthFirst = paths.contains { path in
            guard let first = path.first else { return false }

            return first.type == .crossChain && first.origin == ethAssetHub && first.destination == ethHydration
        }

        XCTAssertTrue(bridgesEthFirst, "No candidate route starts with ETH-Snowbridge XCM to Hydration: \(paths.count) paths")
    }

    func testBestRouteDOTHOLLARPolkadot() throws {
        let params = buildCommonParams()

        let polkadot = try params.chainRegistry.getChainOrError(for: KnowChainId.polkadotAssetHub)
        let hydration = try params.chainRegistry.getChainOrError(for: KnowChainId.hydra)

        let hollarHydraion = try hydration.chainAssetForSymbolOrError("HOLLAR")
        let dotPolkadot = try polkadot.chainAssetForSymbolOrError("DOT")

        do {
            guard
                let amountIn = Decimal(1000).toSubstrateAmount(
                    precision: dotPolkadot.assetDisplayInfo.assetPrecision
                ) else {
                XCTFail("Can't convert amount")
                return
            }

            let fee = try calculateFee(assetIn: dotPolkadot, assetOut: hollarHydraion, amountIn: amountIn)

            let path = fee.route.items.map(\.edge)

            let pathDescription = AssetsExchangeGraphDescription.getDescriptionForPath(
                edges: path,
                chainRegistry: params.chainRegistry
            )

            Logger.shared.info("Route: \(pathDescription)")
        } catch {
            XCTFail("Fee error: \(error)")
        }
    }

    func testCalculateFeeDOTPolkadotUSDTAH() {
        let params = buildCommonParams()

        guard
            let dotPolkadot = params.chainRegistry.getChain(for: KnowChainId.polkadot)?.utilityChainAsset(),
            let usdtAssetHub = params.chainRegistry.getChain(
                for: KnowChainId.polkadotAssetHub
            )?.chainAssetForSymbol("USDT") else {
            XCTFail("No chain or asset")
            return
        }

        guard
            let amountIn = Decimal(1000).toSubstrateAmount(
                precision: dotPolkadot.assetDisplayInfo.assetPrecision
            ) else {
            XCTFail("Can't convert amount")
            return
        }

        do {
            let feeResult = try calculateFee(assetIn: dotPolkadot, assetOut: usdtAssetHub, amountIn: amountIn)

            params.logger.info("Fees: \(feeResult.operationFees)")

        } catch {
            XCTFail("Fee error: \(error)")
        }
    }

    func testCommissionAttachesToLastHydrationSegment() throws {
        let params = buildCommonParams()

        guard
            let dotPolkadot = params.chainRegistry.getChain(for: KnowChainId.polkadot)?.utilityChainAsset(),
            let usdtAssetHub = params.chainRegistry.getChain(
                for: KnowChainId.polkadotAssetHub
            )?.chainAssetForSymbol("USDT") else {
            XCTFail("No chain or asset")
            return
        }

        guard
            let amountIn = Decimal(1000).toSubstrateAmount(
                precision: dotPolkadot.assetDisplayInfo.assetPrecision
            ) else {
            XCTFail("Can't convert amount")
            return
        }

        guard let graph = createGraph(for: params) else {
            XCTFail("No graph")
            return
        }

        let commissionPolicy = AssetExchangeCommissionPolicyFactory.createSwapPolicy(
            assetHubBeneficiaryAddresses: [:],
            logger: params.logger
        )

        let chargingFactory = AssetsExchangeOperationFactory(
            graph: graph,
            pathCostEstimator: MockAssetsExchangePathCostEstimator(),
            commissionPolicy: commissionPolicy,
            operationQueue: params.operationQueue,
            logger: params.logger
        )

        let quoteArgs = AssetConversion.QuoteArgs(
            assetIn: dotPolkadot.chainAssetId,
            assetOut: usdtAssetHub.chainAssetId,
            amount: amountIn,
            direction: .sell
        )

        do {
            let routeWrapper = chargingFactory.createQuoteWrapper(args: quoteArgs, options: AssetExchangeQuoteOptions())
            params.operationQueue.addOperations(routeWrapper.allOperations, waitUntilFinished: true)
            let quote = try routeWrapper.targetOperation.extractNoCancellableResultData()

            let feeWrapper = chargingFactory.createFeeWrapper(
                for: .init(
                    route: quote.route,
                    slippage: BigRational.percent(of: 5),
                    feeAssetId: dotPolkadot.chainAssetId
                )
            )
            params.operationQueue.addOperations(feeWrapper.allOperations, waitUntilFinished: true)
            let fee = try feeWrapper.targetOperation.extractNoCancellableResultData()

            guard let commission = fee.commission else {
                XCTFail("Expected the route to cross Hydration and charge a commission")
                return
            }

            guard let chargingIndex = quote.chargingMetaOperationIndex else {
                XCTFail("Expected the commission to map to a meta operation")
                return
            }

            XCTAssertEqual(
                quote.metaOperations[chargingIndex].assetOut.chainAssetId,
                commission.asset
            )
            XCTAssertEqual(commission.asset.chainId, KnowChainId.hydra)
            XCTAssertLessThan(chargingIndex, quote.metaOperations.count - 1)

            let noCommissionFee = try calculateFee(assetIn: dotPolkadot, assetOut: usdtAssetHub, amountIn: amountIn)

            let rateOfGross = AssetExchangeCommissionConstants.rate.asShareOfGross

            let grossAmountOut = fee.route.amountOut
            let netAmountOut = grossAmountOut - rateOfGross.mul(value: grossAmountOut)

            let noCommissionGrossAmountOut = noCommissionFee.route.amountOut
            let noCommissionNetAmountOut = noCommissionGrossAmountOut
                - rateOfGross.mul(value: noCommissionGrossAmountOut)

            XCTAssertGreaterThanOrEqual(netAmountOut, noCommissionNetAmountOut)
        } catch {
            XCTFail("Fee error: \(error)")
        }
    }

    private func calculateFee(assetIn: ChainAsset, assetOut: ChainAsset, amountIn: Balance) throws -> AssetExchangeFee {
        let params = buildCommonParams()

        let quoteArgs = AssetConversion.QuoteArgs(
            assetIn: assetIn.chainAssetId,
            assetOut: assetOut.chainAssetId,
            amount: amountIn,
            direction: .sell
        )

        guard let factory = createExchangeFactory(for: params) else {
            throw CommonError.undefined
        }

        let routeWrapper = factory.createQuoteWrapper(args: quoteArgs, options: AssetExchangeQuoteOptions())

        params.operationQueue.addOperations(routeWrapper.allOperations, waitUntilFinished: true)

        let quote = try routeWrapper.targetOperation.extractNoCancellableResultData()

        let feeWrapper = factory.createFeeWrapper(
            for: .init(
                route: quote.route,
                slippage: BigRational.percent(of: 5),
                feeAssetId: assetIn.chainAssetId
            )
        )

        params.operationQueue.addOperations(feeWrapper.allOperations, waitUntilFinished: true)

        return try feeWrapper.targetOperation.extractNoCancellableResultData()
    }

    private func findRoute(
        quoteArgs: AssetConversion.QuoteArgs,
        params: AssetExchangeGraphProvidingParams
    ) throws -> AssetExchangeRoute? {
        guard let factory = createExchangeFactory(for: params) else {
            return nil
        }

        let routeWrapper = factory.createQuoteWrapper(args: quoteArgs, options: AssetExchangeQuoteOptions())

        params.operationQueue.addOperations(routeWrapper.allOperations, waitUntilFinished: true)

        return try routeWrapper.targetOperation.extractNoCancellableResultData().route
    }

    private func createExchangeFactory(for params: AssetExchangeGraphProvidingParams) -> AssetsExchangeOperationFactoryProtocol? {
        guard let graph = createGraph(for: params) else {
            return nil
        }

        return AssetsExchangeOperationFactory(
            graph: graph,
            pathCostEstimator: MockAssetsExchangePathCostEstimator(),
            commissionPolicy: AssetExchangeNoCommissionPolicy(),
            operationQueue: params.operationQueue,
            logger: params.logger
        )
    }

    private func createGraph(
        for params: AssetExchangeGraphProvidingParams
    ) -> AssetsExchangeGraphProtocol? {
        let exchangeStateRegistrar = AssetsExchangeStateMediator()

        let feeSupportProvider = AssetsExchangeFeeSupportProvider(
            feeSupportFetchersProvider: AssetExchangeFeeSupportFetchersProvider(
                chainRegistry: params.chainRegistry,
                operationQueue: params.operationQueue,
                logger: params.logger
            ),
            operationQueue: params.operationQueue,
            logger: params.logger
        )

        let delayedCallExecProvider = WalletDelayedExecutionProvider(
            selectedWallet: params.wallet,
            repository: WalletDelayedExecutionRepository(userStorageFacade: params.userDataStorageFacade),
            operationQueue: params.operationQueue,
            logger: params.logger
        )

        let pathCostEstimator = MockAssetsExchangePathCostEstimator()

        let graphProvider = AssetsExchangeGraphProvider(
            selectedWallet: params.wallet,
            chainRegistry: params.chainRegistry,
            supportedExchangeProviders: [
                CrosschainAssetsExchangeProvider(
                    wallet: params.wallet,
                    syncService: XcmTransfersSyncService(
                        config: ApplicationConfig.shared,
                        operationQueue: params.operationQueue
                    ),
                    chainRegistry: params.chainRegistry,
                    pathCostEstimator: pathCostEstimator,
                    fungibilityPreservationProvider: AssetFungibilityPreservationProvider.createFromKnownChains(),
                    signingWrapperFactory: SigningWrapperFactory(),
                    userStorageFacade: params.userDataStorageFacade,
                    substrateStorageFacade: params.substrateStorageFacade,
                    operationQueue: params.operationQueue,
                    logger: params.logger
                ),

                AssetsHubExchangeProvider(
                    wallet: params.wallet,
                    chainRegistry: params.chainRegistry,
                    pathCostEstimator: pathCostEstimator,
                    signingWrapperFactory: SigningWrapperFactory(),
                    userStorageFacade: params.userDataStorageFacade,
                    substrateStorageFacade: params.substrateStorageFacade,
                    exchangeStateRegistrar: exchangeStateRegistrar,
                    operationQueue: params.operationQueue,
                    logger: params.logger
                ),

                AssetsHydraExchangeProvider(
                    selectedWallet: params.wallet,
                    chainRegistry: params.chainRegistry,
                    pathCostEstimator: pathCostEstimator,
                    userStorageFacade: params.userDataStorageFacade,
                    substrateStorageFacade: params.substrateStorageFacade,
                    exchangeStateRegistrar: exchangeStateRegistrar,
                    operationQueue: params.operationQueue,
                    logger: params.logger
                )
            ],
            feeSupportProvider: feeSupportProvider,
            suffiencyProvider: AssetExchangeSufficiencyProvider(),
            delayedCallExecProvider: delayedCallExecProvider,
            operationQueue: params.operationQueue,
            logger: params.logger
        )

        graphProvider.setup()
        feeSupportProvider.setup()
        delayedCallExecProvider.setup()

        var actualGraph: AssetsExchangeGraphProtocol?

        graphProvider.subscribeGraph(
            self,
            notifyingIn: .global()
        ) { graph in
            actualGraph = graph
        }

        let expectation = XCTestExpectation()

        DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(10)) {
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 60)

        graphProvider.throttle()
        feeSupportProvider.throttle()

        return actualGraph
    }

    private func buildCommonParams() -> AssetExchangeGraphProvidingParams {
        let substrateStorageFacade = SubstrateStorageTestFacade()
        let userDataStorageFacade = UserDataStorageTestFacade()
        let chainRegistry = ChainRegistryFacade.setupForIntegrationTest(with: substrateStorageFacade)

        let logger = Logger.shared
        let operationQueue = OperationQueue()

        let wallet = AccountGenerator.generateMetaAccount(type: .watchOnly)

        return .init(
            wallet: wallet,
            substrateStorageFacade: substrateStorageFacade,
            userDataStorageFacade: userDataStorageFacade,
            chainRegistry: chainRegistry,
            config: ApplicationConfig.shared,
            operationQueue: operationQueue,
            keychain: InMemoryKeychain(),
            settingsManager: InMemorySettingsManager(),
            logger: logger
        )
    }
}
