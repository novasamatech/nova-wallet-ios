import XCTest
import Cuckoo
import Foundation_iOS
@testable import novawallet

final class ExchangerAvailabilityTests: XCTestCase {
    func testRegionRefusedByARequestRemovesExchangerEdges() {
        let context = ExchangerEdgesTestContext(answers: [.available])

        context.availability.refresh()
        let published = context.settle()
        let mark = ExchangerSendMark()
        mark.markSent()
        context.availability.refuseRegion(for: mark)

        XCTAssertEqual(published, [0, 2])
        XCTAssertEqual(context.settle(), [0, 2, 0])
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
    private(set) var edgeCounts: [Int] = []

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

        let client = MockExchangerApiClientProtocol()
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

        provider.setup()
        provider.subscribeExchanges(self, notifyingIn: syncQueue) { [weak self] exchanges in
            self?.edgeCounts.append(exchanges.compactMap { $0 as? ExchangerAssetsExchange }.flatMap(\.edges).count)
        }
    }

    func settle() -> [Int] {
        operationQueue.waitUntilAllOperationsAreFinished()
        syncQueue.sync {}

        return syncQueue.sync { edgeCounts }
    }
}
