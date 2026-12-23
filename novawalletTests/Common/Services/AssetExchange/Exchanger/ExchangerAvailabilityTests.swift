import XCTest
import Cuckoo
import Foundation_iOS
import Operation_iOS
@testable import novawallet

final class ExchangerAvailabilityTests: XCTestCase {
    func testEmptyProviderDistinguishesIdleRefreshingAndFinishedChecks() {
        let context = ExchangerEdgesTestContext(answers: [.inconclusive, .refused])
        XCTAssertEqual(context.settle(), [0])
        context.availability.refresh()
        XCTAssertEqual(context.settle(), [0, 0])
        context.availability.refresh()
        XCTAssertEqual(context.settle(), [0, 0, 0, 0])
        XCTAssertEqual(context.pendingStates, [true, false, true, false])
    }

    func testChainChangesPublishOnlyWhenPairsChange() throws {
        let context = ExchangerEdgesTestContext(answers: [.available])
        context.availability.refresh()
        XCTAssertEqual(context.settle(), [0, 2])

        let publish = try XCTUnwrap(context.publishChanges)
        let chain = context.assetHub
        publish([.update(newItem: chain)])
        XCTAssertEqual(context.settle(), [0, 2])
        publish([.update(newItem: chain.updatingSyncMode(for: .disabled))])
        XCTAssertEqual(context.settle(), [0, 2, 0])
        publish([.update(newItem: chain)])
        XCTAssertEqual(context.settle(), [0, 2, 0, 2])
        publish([.delete(deletedIdentifier: chain.chainId)])
        XCTAssertEqual(context.settle(), [0, 2, 0, 2, 0])
        publish([.insert(newItem: chain)])
        XCTAssertEqual(context.settle(), [0, 2, 0, 2, 0, 2])
    }

    func testExchangerDetailsSurviveTypeErasureForBothQuoteDirections() throws {
        let context = ExchangerEdgesTestContext(answers: [.available])
        context.availability.refresh()
        XCTAssertEqual(context.settle(), [0, 2])
        let edge = try XCTUnwrap(context.edges.first { $0.payAsset.chain.isPureEvm })
        let quote = ExchangerQuote(
            pair: .init(pay: edge.origin, receive: edge.destination),
            payAmount: 100,
            receiveEstimate: 200,
            limits: .init(min: 5, max: nil),
            durationMinutes: 10 ... 20,
            warning: "estimate"
        )
        var sides: [ExchangerQuoteSide] = []
        stub(context.client) { stub in
            when(stub.createQuoteWrapper(for: any(), sendMark: any())).then { request, _ in
                sides.append(request.requested)
                return .createWithResult(.quote(quote))
            }
        }

        let graph = MockAssetsExchangeGraphProtocol().applyDefault(
            paths: [], exchangerPaths: [[AnyAssetExchangeEdge(edge)]]
        )
        let factory = AssetsExchangeOperationFactory(
            graph: graph,
            pathCostEstimator: MockAssetsExchangePathCostEstimator(),
            commissionPolicy: AssetExchangeNoCommissionPolicy(),
            operationQueue: context.operationQueue,
            logger: Logger.shared
        )
        for direction in [AssetConversion.Direction.sell, .buy] {
            let args = AssetConversion.QuoteArgs(
                assetIn: edge.origin, assetOut: edge.destination,
                amount: direction == .sell ? quote.payAmount : quote.receiveEstimate, direction: direction
            )
            let wrapper = factory.createQuoteWrapper(args: args, scope: .automatic)
            let completed = expectation(description: "Exchanger quote")
            wrapper.targetOperation.completionBlock = { completed.fulfill() }
            context.operationQueue.addOperations(wrapper.allOperations, waitUntilFinished: false)
            wait(for: [completed], timeout: Constants.defaultExpectationDuration)

            let result = try wrapper.targetOperation.extractNoCancellableResultData()
            XCTAssertEqual(result.route.amountIn, quote.payAmount)
            XCTAssertEqual(result.route.amountOut, quote.receiveEstimate)
            XCTAssertEqual(result.exchangerDetails, quote)
            XCTAssertEqual(AssetExchangeQuoteScope.requoting(result), .automatic)
        }
        XCTAssertEqual(sides, [.pay(100), .receive(200)])
    }

    func testQuoteRefusalRemovesPublishedExchangerEdges() throws {
        let context = ExchangerEdgesTestContext(answers: [.available])
        context.availability.refresh()
        XCTAssertEqual(context.settle(), [0, 2])
        let edge = try XCTUnwrap(context.edges.first)
        stub(context.client) { stub in
            when(stub.createQuoteWrapper(for: any(), sendMark: any())).then { _, mark in
                mark.markSent()
                return .createWithError(ExchangerApiError.regionRefused)
            }
        }

        let wrapper = edge.quoteWithDetails(amount: 100, direction: .sell)
        context.operationQueue.addOperations(wrapper.allOperations, waitUntilFinished: false)

        XCTAssertEqual(context.settle(), [0, 2, 0])
        XCTAssertThrowsError(try wrapper.targetOperation.extractNoCancellableResultData()) { error in
            XCTAssertEqual(error as? ExchangerQuoteError, .regionRefused)
        }
    }

    func testCheckAnsweringNotAvailableRemovesExchangerEdges() {
        let context = ExchangerEdgesTestContext(answers: [.available, .refused])

        context.availability.refresh()
        let published = context.settle()
        context.availability.refresh()

        XCTAssertEqual(published, [0, 2])
        XCTAssertEqual(context.settle(), [0, 2, 0])
    }
}

private final class ExchangerEdgesTestContext {
    let operationQueue: OperationQueue
    let syncQueue: DispatchQueue
    let availability: ExchangerAvailability
    let provider: ExchangerAssetsExchangeProvider
    let client = MockExchangerApiClientProtocol()
    let assetHub: ChainModel
    private(set) var publishChanges: (([DataProviderChange<ChainModel>]) -> Void)?
    private(set) var edges: [ExchangerExchangeEdge] = []
    private(set) var edgeCounts: [Int] = []
    private(set) var pendingStates: [Bool] = []

    init(answers: [ExchangerRegionAnswer]) {
        let assetHub = ChainModelGenerator.generateChain(
            defaultChainId: KnowChainId.polkadotAssetHub,
            generatingAssets: 1,
            addressPrefix: 0
        )
        let ethereum = ChainModelGenerator.generateChain(
            assets: [ChainModelGenerator.generateAssetWithId(0, type: .evmNative)],
            defaultChainId: KnowChainId.ethereum,
            addressPrefix: 0,
            hasSubstrateRuntime: false,
            isEthereumBased: true
        )
        let catalogue = ExchangerAssetList(
            assets: [assetHub, ethereum].map {
                ExchangerListedAsset(chainAssetId: ChainAssetId(chainId: $0.chainId, assetId: 0), canSend: true, canReceive: true)
            },
            freshUntil: 60
        )

        self.assetHub = assetHub
        let client = self.client
        var pendingAnswers = answers
        stub(client) { stub in
            when(stub.createRegionCheckWrapper(intent: any(), sendMark: any())).then { _, mark in
                mark.markSent()
                return .createWithResult(pendingAnswers.removeFirst())
            }
            when(stub.createAssetsWrapper(intent: any())).then { _ in .createWithResult(catalogue) }
        }

        let operationQueue = OperationQueue()
        let syncQueue = DispatchQueue(label: "io.novawallet.tests.exchanger.edges")
        let chainRegistry = MockChainRegistryProtocol().applyDefault(for: [assetHub, ethereum])
        let availability = ExchangerAvailability(
            client: client,
            applicationHandler: ApplicationHandler(),
            operationQueue: operationQueue,
            timeProvider: { 0 },
            logger: Logger.shared
        )

        self.operationQueue = operationQueue
        self.syncQueue = syncQueue
        self.availability = availability
        provider = ExchangerAssetsExchangeProvider(
            availability: availability,
            chainRegistry: chainRegistry,
            pathCostEstimator: MockAssetsExchangePathCostEstimator(),
            operationQueue: operationQueue,
            syncQueue: syncQueue,
            logger: Logger.shared
        ) { _ in
            ExchangerExecutionContext(
                wallet: AccountGenerator.generateMetaAccount(),
                apiClient: client,
                availability: availability,
                store: MockSwapHistoryStoreProtocol(),
                tracker: MockExchangerOrderTracking(),
                depositHostFactory: MockExchangerDepositHostFactoryProtocol(),
                chainRegistry: chainRegistry,
                priceStore: AssetExchangePriceStore(assetListObservable: .init(state: .init(value: .init()))),
                operationQueue: operationQueue,
                timeProvider: { Date() },
                logger: Logger.shared
            )
        }

        stub(chainRegistry) { stub in
            stub.chainsSubscribe(
                any(), runningInQueue: any(), filterStrategy: any(), updateClosure: any()
            ).then { [weak self] _, queue, strategy, callback in
                var chains: [ChainModel.Id: ChainModel] = [:]
                self?.publishChanges = { changes in
                    let filtered = strategy?.filter(changes, using: chains) ?? changes
                    chains = changes.mergeToDict(chains)
                    queue.async { callback(filtered) }
                }
                self?.publishChanges?([.insert(newItem: assetHub), .insert(newItem: ethereum)])
            }
        }

        provider.setup()
        provider.subscribeExchanges(self, notifyingIn: syncQueue) { [weak self] exchanges in
            guard let self else { return }
            pendingStates.append(exchanges == nil)
            edges = (exchanges ?? []).compactMap { $0 as? ExchangerAssetsExchange }.flatMap(\.edges)
            edgeCounts.append(edges.count)
        }
    }

    func settle() -> [Int] {
        operationQueue.waitUntilAllOperationsAreFinished()
        syncQueue.sync {}

        return syncQueue.sync { edgeCounts }
    }
}
