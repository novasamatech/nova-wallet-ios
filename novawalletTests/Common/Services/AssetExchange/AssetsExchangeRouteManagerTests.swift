import XCTest
import Cuckoo
@testable import novawallet
import Operation_iOS
import BigInt

final class AssetsExchangeRouteManagerTests: XCTestCase {
    func testBuyQuoteIsGrossedUpAtSwapSite() throws {
        let factory = AssetsExchangeOperationFactory(
            graph: CommissionTestFixtures.makeGraph(paths: [CommissionTestFixtures.createPath([.hydraSwap])]),
            pathCostEstimator: MockAssetsExchangePathCostEstimator(),
            commissionPolicy: CommissionTestFixtures.createPolicy(),
            operationQueue: OperationQueue(),
            logger: Logger.shared
        )

        let wrapper = factory.createQuoteWrapper(
            args: AssetConversion.QuoteArgs(
                assetIn: CommissionTestFixtures.asset(0),
                assetOut: CommissionTestFixtures.asset(1),
                amount: 1_000_000_000,
                direction: .buy
            ),
            scope: .automatic
        )

        OperationQueue().addOperations(wrapper.allOperations, waitUntilFinished: true)

        let quote = try wrapper.targetOperation.extractNoCancellableResultData()

        XCTAssertEqual(quote.route.amountOut, 1_008_500_000)
    }

    func testNonChargingPathIsNotGrossedUp() throws {
        let path = CommissionTestFixtures.createPath([.crossChain])

        let manager = AssetsExchangeRouteManager(
            possiblePaths: [path],
            pathCostEstimator: MockAssetsExchangePathCostEstimator(),
            commissionPolicy: CommissionTestFixtures.createPolicy(),
            operationQueue: OperationQueue(),
            logger: Logger.shared
        )

        let wrapper = manager.fetchRoute(for: 1_000_000_000, direction: .buy)

        OperationQueue().addOperations(wrapper.allOperations, waitUntilFinished: true)

        let route = try XCTUnwrap(try wrapper.targetOperation.extractNoCancellableResultData())

        XCTAssertEqual(route.amountOut, 1_000_000_000)
    }

    func testSellQuoteIsNeverGrossedUp() throws {
        let path = CommissionTestFixtures.createPath([.hydraSwap])

        let manager = AssetsExchangeRouteManager(
            possiblePaths: [path],
            pathCostEstimator: MockAssetsExchangePathCostEstimator(),
            commissionPolicy: CommissionTestFixtures.createPolicy(),
            operationQueue: OperationQueue(),
            logger: Logger.shared
        )

        let wrapper = manager.fetchRoute(for: 1_000_000_000, direction: .sell)

        OperationQueue().addOperations(wrapper.allOperations, waitUntilFinished: true)

        let route = try XCTUnwrap(try wrapper.targetOperation.extractNoCancellableResultData())

        XCTAssertEqual(route.amountIn, 1_000_000_000)
    }

    func testSellRouteRanksOnNetOutput() throws {
        let route = try fetchSellRoute(hydraQuote: 101_000_000_000, assetHubQuote: 100_500_000_000)

        let gross: Balance = 101_000_000_000
        let netOfCharged = gross - AssetExchangeCommissionConstants.rate.asShareOfGross.mul(value: gross)

        XCTAssertLessThan(netOfCharged, 100_500_000_000)

        XCTAssertEqual(route.items.first?.edge.type, .assetHubSwap)
        XCTAssertEqual(route.amountOut, 100_500_000_000)
    }

    func testSellRouteRankingIsUnchangedWhenNoPathChargesCommission() throws {
        let route = try fetchSellRoute(
            hydraQuote: 101_000_000_000,
            assetHubQuote: 100_500_000_000,
            chargingEdgeType: .crossChain
        )

        XCTAssertEqual(route.amountOut, 101_000_000_000)
    }

    func testBuyRouteRanksOnGrossedUpInput() throws {
        let route = try fetchBuyRoute(hydraAmountIn: 100_000_000_000, assetHubAmountIn: 100_600_000_000)

        XCTAssertEqual(route.items.first?.edge.type, .assetHubSwap)
        XCTAssertEqual(route.amountIn, 100_600_000_000)
        XCTAssertEqual(route.amountOut, 1_000_000_000)
    }

    func testChargingBuyWinnerIsQuotedForGrossTarget() throws {
        let route = try fetchBuyRoute(hydraAmountIn: 100_000_000_000, assetHubAmountIn: 101_000_000_000)

        XCTAssertEqual(route.items.first?.edge.type, .hydraSwap)
        XCTAssertEqual(route.amountIn, 100_850_000_000)
        XCTAssertEqual(route.amountOut, 1_008_500_000)
    }

    func testNonChargingBuyWinnerIsQuotedOnce() throws {
        let counter = QuoteCallCounter()

        let path = makeSingleEdgePath(type: .assetHubSwap) { amount, _ in
            counter.increment()
            return amount
        }

        let manager = AssetsExchangeRouteManager(
            possiblePaths: [path],
            pathCostEstimator: MockAssetsExchangePathCostEstimator(),
            commissionPolicy: CommissionTestFixtures.createPolicy(),
            operationQueue: OperationQueue(),
            logger: Logger.shared
        )

        let wrapper = manager.fetchRoute(for: 1_000_000_000, direction: .buy)

        OperationQueue().addOperations(wrapper.allOperations, waitUntilFinished: true)

        _ = try XCTUnwrap(try wrapper.targetOperation.extractNoCancellableResultData())

        XCTAssertEqual(counter.count, 1)
    }

    func testAutomaticQuotesPreferOnChainAndFallBackOnlyWhenNoCandidateCanFill() throws {
        let calls = QuoteCallCounter()
        let fallback = makeSingleEdgePath(type: .exchanger) { _, _ in
            calls.increment()
            return 500
        }
        let winner = makeSingleEdgePath(type: .assetHubSwap, quote: 100)
        let cannotFill = makeSingleEdgePath(type: .hydraSwap) { _, _ in
            throw AssetConversionOperationError.quoteCalcFailed
        }

        for direction in [AssetConversion.Direction.sell, .buy] {
            let previousCalls = calls.count
            let route = try fetchRoute(direction, onChain: [cannotFill, winner], exchanger: [fallback])
            XCTAssertEqual(route?.items.first?.edge.type, .assetHubSwap)
            XCTAssertNil(route?.items.first?.details)
            XCTAssertEqual(calls.count, previousCalls)

            for paths in [[], [cannotFill]] {
                let automatic = try fetchRoute(direction, onChain: paths, exchanger: [fallback])
                XCTAssertEqual(automatic?.items.first?.edge.type, .exchanger)
                XCTAssertNil(try fetchRoute(direction, scope: .onChain, onChain: paths, exchanger: [fallback]))
            }
            XCTAssertEqual(calls.count, previousCalls + 2)
        }
    }

    func testUnreachableOnChainCandidatePreventsExchangerFallback() throws {
        let cannotFill = makeSingleEdgePath(type: .hydraSwap) { _, _ in
            throw AssetConversionOperationError.tradeDisabled
        }
        let fallback = makeSingleEdgePath(type: .exchanger) { _, _ in
            XCTFail("Unexpected exchanger quote")
            return 500
        }

        let errors: [Error] = [URLError(.timedOut), CommonError.dataCorruption, BaseOperationError.parentOperationCancelled]
        for error in errors {
            let unreachable = makeSingleEdgePath(type: .assetHubSwap) { _, _ in throw error }
            XCTAssertNil(try fetchRoute(.sell, onChain: [cannotFill, unreachable], exchanger: [fallback]))
        }
    }

    func testNoExchangerRouteReturnsNilUnlessACandidateBlocksTheQuote() throws {
        XCTAssertNil(try fetchRoute(.sell, onChain: [], exchanger: []))

        let unavailable = ExchangerQuoteError.unavailable(.serviceUnavailable)
        let limit = ExchangerQuoteError.outOfRange(
            reason: .belowMinimum,
            limits: ExchangerPayLimits(min: 5, max: nil),
            payAsset: CommissionTestFixtures.chainAsset(0)
        )
        let cases: [(errors: [ExchangerQuoteError], expected: ExchangerQuoteError)] = [
            ([unavailable], unavailable),
            ([unavailable, limit], limit),
            ([limit, unavailable], limit),
            ([unavailable, limit, .regionRefused], .regionRefused),
            ([.regionRefused, limit, unavailable], .regionRefused)
        ]
        for (errors, expected) in cases {
            let paths = errors.map { error in
                makeSingleEdgePath(type: .exchanger) { _, _ in throw error }
            }
            XCTAssertThrowsError(try fetchRoute(.buy, onChain: [], exchanger: paths)) { result in
                XCTAssertEqual(result as? ExchangerQuoteError, expected, "\(errors)")
            }
        }
    }

    func testFetchRouteIsNilWhenEveryCandidateFails() throws {
        let manager = AssetsExchangeRouteManager(
            possiblePaths: [
                makeSingleEdgePath(type: .hydraSwap) { _, _ in throw AssetConversionOperationError.quoteCalcFailed },
                makeSingleEdgePath(type: .assetHubSwap) { _, _ in throw URLError(.timedOut) }
            ],
            pathCostEstimator: MockAssetsExchangePathCostEstimator(),
            commissionPolicy: CommissionTestFixtures.createPolicy(),
            operationQueue: OperationQueue(),
            logger: Logger.shared
        )

        let wrapper = manager.fetchRoute(for: 1_000_000_000, direction: .sell)

        OperationQueue().addOperations(wrapper.allOperations, waitUntilFinished: true)

        XCTAssertNil(try wrapper.targetOperation.extractNoCancellableResultData())
    }
}

private extension AssetsExchangeRouteManagerTests {
    func fetchRoute(
        _ direction: AssetConversion.Direction,
        scope: AssetExchangeQuoteScope = .automatic,
        onChain: [AssetExchangeGraphPath],
        exchanger: [AssetExchangeGraphPath]
    ) throws -> AssetExchangeRoute? {
        let graph = MockAssetsExchangeGraphProtocol().applyDefault(paths: onChain, exchangerPaths: exchanger)
        let factory = AssetsExchangeOperationFactory(
            graph: graph,
            pathCostEstimator: MockAssetsExchangePathCostEstimator(),
            commissionPolicy: AssetExchangeNoCommissionPolicy(),
            operationQueue: OperationQueue(),
            logger: Logger.shared
        )
        let args = AssetConversion.QuoteArgs(
            assetIn: CommissionTestFixtures.asset(0),
            assetOut: CommissionTestFixtures.asset(1),
            amount: 100,
            direction: direction
        )
        let wrapper = factory.createRouteWrapper(for: args, scope: scope)
        let completed = expectation(description: "Route selection")
        wrapper.targetOperation.completionBlock = { completed.fulfill() }
        factory.operationQueue.addOperations(wrapper.allOperations, waitUntilFinished: false)
        wait(for: [completed], timeout: Constants.defaultExpectationDuration)

        if onChain.isEmpty, scope == .automatic {
            verify(graph, times(1)).fetchPaths(
                from: any(), to: any(), maxTopPaths: any(), scope: equal(to: .exchanger(max: 3))
            )
        }

        return try wrapper.targetOperation.extractNoCancellableResultData()
    }

    func makeSingleEdgePath(
        type: AssetExchangeEdgeType,
        quoteClosure: @escaping (Balance, AssetConversion.Direction) throws -> Balance
    ) -> AssetExchangeGraphPath {
        [
            AnyAssetExchangeEdge(
                StubAssetExchangeEdge(
                    origin: CommissionTestFixtures.asset(0),
                    destination: CommissionTestFixtures.asset(1),
                    type: type,
                    chain: CommissionTestFixtures.chain,
                    quoteClosure: quoteClosure
                )
            )
        ]
    }

    func makeSingleEdgePath(type: AssetExchangeEdgeType, quote: Balance) -> AssetExchangeGraphPath {
        makeSingleEdgePath(type: type) { _, _ in quote }
    }

    func fetchSellRoute(
        hydraQuote: Balance,
        assetHubQuote: Balance,
        chargingEdgeType: AssetExchangeEdgeType = .hydraSwap
    ) throws -> AssetExchangeRoute {
        let manager = AssetsExchangeRouteManager(
            possiblePaths: [
                makeSingleEdgePath(type: chargingEdgeType, quote: hydraQuote),
                makeSingleEdgePath(type: .assetHubSwap, quote: assetHubQuote)
            ],
            pathCostEstimator: MockAssetsExchangePathCostEstimator(),
            commissionPolicy: CommissionTestFixtures.createPolicy(),
            operationQueue: OperationQueue(),
            logger: Logger.shared
        )

        let wrapper = manager.fetchRoute(for: 1_000_000_000, direction: .sell)

        OperationQueue().addOperations(wrapper.allOperations, waitUntilFinished: true)

        return try XCTUnwrap(try wrapper.targetOperation.extractNoCancellableResultData())
    }

    func fetchBuyRoute(hydraAmountIn: Balance, assetHubAmountIn: Balance) throws -> AssetExchangeRoute {
        let amountOut: Balance = 1_000_000_000

        let manager = AssetsExchangeRouteManager(
            possiblePaths: [
                makeSingleEdgePath(type: .hydraSwap) { amount, _ in amount * hydraAmountIn / amountOut },
                makeSingleEdgePath(type: .assetHubSwap) { amount, _ in amount * assetHubAmountIn / amountOut }
            ],
            pathCostEstimator: MockAssetsExchangePathCostEstimator(),
            commissionPolicy: CommissionTestFixtures.createPolicy(),
            operationQueue: OperationQueue(),
            logger: Logger.shared
        )

        let wrapper = manager.fetchRoute(for: amountOut, direction: .buy)

        OperationQueue().addOperations(wrapper.allOperations, waitUntilFinished: true)

        return try XCTUnwrap(try wrapper.targetOperation.extractNoCancellableResultData())
    }
}

private final class QuoteCallCounter {
    private(set) var count = 0

    func increment() {
        count += 1
    }
}
