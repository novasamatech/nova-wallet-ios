import XCTest
import UIKit
import Cuckoo
import Operation_iOS
import Foundation_iOS
@testable import novawallet

final class ExchangerOrderTrackerTests: XCTestCase {
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private let operationQueue = OperationQueue()
    private let storageFacade = UserDataStorageTestFacade()
    private let apiClient = MockExchangerApiClientProtocol()
    private let eventCenter = MockEventCenterProtocol().applyingDefaultStub()

    func testUnsettledFinalOrderFiresHookOnceOnActivation() throws {
        var tracked = pendingState()
        tracked.state = .completed
        let record = try saveSwap(tracked: tracked)

        let tracker = makeTracker()
        tracker.activate()
        drain()
        let relaunchedTracker = makeTracker()
        relaunchedTracker.activate()
        drain()

        verify(eventCenter, times(1)).notify(with: any())
        verify(apiClient, never()).createOrderStatusWrapper(orderId: any(), intent: any())
        XCTAssertNotNil(try fetchRecord(record.localId)?.order?.finalHandledAt)
    }

    func testFiveFailedRequestsInARowReportLostConnectionUntilAnAnswer() throws {
        let record = try saveSwap(tracked: pendingState())
        stubStatus(.createWithError(ExchangerApiError.serviceUnavailable))

        let tracker = makeTracker()
        tracker.observe(record.localId, by: self)
        tracker.activate()
        drain()
        (1 ..< 4).forEach { _ in trigger(tracker, after: 10) }
        let lostAfterFourFailures = tracker.lostConnectionOrders.state
        trigger(tracker, after: 10)
        let lostAfterFiveFailures = tracker.lostConnectionOrders.state
        let answer = status(of: record, state: .confirming)
        stubStatus(.createWithResult(answer))
        trigger(tracker, after: 10)

        XCTAssertEqual(lostAfterFourFailures, [])
        XCTAssertEqual(lostAfterFiveFailures, [record.localId])
        XCTAssertEqual(tracker.lostConnectionOrders.state, [])
    }

    func testOrderDescriptionRedactsOrderId() throws {
        let order = try XCTUnwrap(makeRecord(metaId: "wallet", tracked: pendingState()).order)

        XCTAssertFalse("\(order)".contains(order.orderId))
        XCTAssertFalse(String(reflecting: order).contains(order.orderId))
    }
}

private extension ExchangerOrderTrackerTests {
    func makeTracker() -> ExchangerOrderTracker {
        let store = SwapHistoryStore(storageFacade: storageFacade)

        return ExchangerOrderTracker(
            apiClient: apiClient,
            store: store,
            settler: ExchangerOrderSettler(
                store: store,
                eventCenter: eventCenter,
                visibilityWriter: AssetVisibilityWriter(
                    storageFacade: storageFacade,
                    writeQueue: operationQueue,
                    workQueue: operationQueue,
                    logger: Logger.shared
                ),
                chainRegistry: MockChainRegistryProtocol().applyDefault(for: []),
                operationQueue: operationQueue,
                timeProvider: { [unowned self] in now },
                logger: Logger.shared
            ),
            applicationHandler: ApplicationHandler(),
            operationQueue: operationQueue,
            timeProvider: { [unowned self] in now },
            isApplicationActive: { true },
            logger: Logger.shared
        )
    }

    func drain() {
        while operationQueue.operationCount > 0 {
            operationQueue.waitUntilAllOperationsAreFinished()
        }
    }

    func trigger(_ tracker: ExchangerOrderTracker, after interval: TimeInterval) {
        now.addTimeInterval(interval)
        tracker.didTrigger(scheduler: MockSchedulerProtocol())
        drain()

        let delivered = expectation(description: "main queue")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 1)
    }

    func stubStatus(_ wrapper: @escaping @autoclosure () -> CompoundOperationWrapper<ExchangerOrderStatus>) {
        stub(apiClient) { stub in
            when(stub.createOrderStatusWrapper(orderId: any(), intent: any())).then { _ in wrapper() }
        }
    }

    func saveSwap(tracked: ExchangerOrderTrackedState) throws -> SwapHistoryRecord {
        let record = makeRecord(metaId: AccountGenerator.generateMetaAccount().metaId, tracked: tracked)
        let wrapper = SwapHistoryStore(storageFacade: storageFacade).createSaveWrapper(for: record)
        operationQueue.addOperations(wrapper.allOperations, waitUntilFinished: true)
        try wrapper.targetOperation.extractNoCancellableResultData()

        return record
    }

    func fetchRecord(_ localId: UUID) throws -> SwapHistoryRecord? {
        let wrapper = SwapHistoryStore(storageFacade: storageFacade).createRecordWrapper(for: localId)
        operationQueue.addOperations(wrapper.allOperations, waitUntilFinished: true)

        return try wrapper.targetOperation.extractNoCancellableResultData()
    }

    func pendingState() -> ExchangerOrderTrackedState {
        ExchangerOrderTrackedState(state: .awaitingDeposit, pollAfterSeconds: 30, nextCheckAt: now)
    }

    func makeRecord(metaId: MetaAccountModel.Id, tracked: ExchangerOrderTrackedState) -> SwapHistoryRecord {
        let usdt = ChainAssetId(chainId: "assetHub", assetId: 1984)
        let eth = ChainAssetId(chainId: "ethereum", assetId: 0)

        return SwapHistoryRecord(
            localId: UUID(),
            metaId: metaId,
            createdAt: now,
            payChainAssetId: ChainAssetId(chainId: "hydration", assetId: 0),
            receiveChainAssetId: eth,
            feeChainAssetId: ChainAssetId(chainId: "polkadot", assetId: 0),
            amountIn: 10_000_000_000,
            amountOutEstimate: 1_000_000_000_000_000,
            routeKind: .mixed,
            legs: [SwapHistoryLeg(assetOut: usdt, label: .transfer), SwapHistoryLeg(assetOut: eth, label: .exchange)],
            order: ExchangerOrderRecord(
                orderId: "order0000000001",
                payAsset: usdt,
                receiveAsset: eth,
                payAmount: ExchangerAmount(units: 125, scale: 1),
                depositAddress: "deposit",
                payoutAddress: "payout",
                refundAddress: "refund",
                localPhase: .handedOff,
                depositTxHash: "0xdeposit",
                tracked: tracked
            )
        )
    }

    func status(of record: SwapHistoryRecord, state: ExchangerOrderState) -> ExchangerOrderStatus {
        ExchangerOrderStatus(
            orderId: record.order?.orderId ?? "",
            state: state,
            pollAfterSeconds: nil,
            payAmount: ExchangerAmountPair(expected: nil, actual: record.order?.payAmount),
            receiveAmount: ExchangerAmountPair(expected: nil, actual: ExchangerAmount(units: 1, scale: 3)),
            depositAddress: nil,
            payoutAddress: nil,
            refundAddress: nil,
            depositTxHash: nil,
            payoutTxHash: "0xpayout",
            refund: ExchangerRefund(amount: nil, txHash: nil),
            createdAt: nil,
            updatedAt: nil
        )
    }
}
