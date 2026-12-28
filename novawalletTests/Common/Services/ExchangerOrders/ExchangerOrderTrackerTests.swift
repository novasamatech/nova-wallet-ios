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
    private lazy var historyStore = SwapHistoryStore(storageFacade: storageFacade)
    private lazy var historyFactory = SwapHistorySubscriptionFactory(
        storageFacade: storageFacade,
        operationQueue: operationQueue,
        logger: Logger.shared
    )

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
        verify(apiClient, never()).createOrderStatusWrapper(orderId: any(), orderKey: any(), intent: any())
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

    func testHistoryListAndDetailsShareChangesButOnlyListSortsSameSecondSwaps() throws {
        let earlier = try saveSwap(tracked: pendingState())
        now.addTimeInterval(0.5)
        let later = try saveSwap(tracked: pendingState(), metaId: earlier.metaId)
        let tracker = makeTracker()
        tracker.lostConnectionOrders.state = [earlier.localId, later.localId]

        let list = HistoryOutput()
        let details = HistoryOutput()
        let listInteractor = makeHistory(for: earlier.metaId, tracker: tracker, output: list)
        let detailsInteractor = makeHistory(
            for: earlier.metaId,
            recordId: earlier.localId,
            tracker: tracker,
            output: details
        )

        let loaded = [list.expectRecords([later, earlier]), details.expectRecords([earlier])]
        listInteractor.setup()
        detailsInteractor.setup()
        wait(for: loaded + [list.priceLoaded, details.priceLoaded], timeout: 5)
        XCTAssertEqual(list.lostOrderIds, [earlier.localId, later.localId])
        XCTAssertEqual(details.lostOrderIds, [earlier.localId])

        let removed = [list.expectRecords([later]), details.expectRecords([])]
        try run(historyStore.createRecordDeleteWrapper(for: earlier.localId))
        withExtendedLifetime((listInteractor, detailsInteractor)) {
            wait(for: removed, timeout: 5)
        }
        XCTAssertEqual(list.lostOrderIds, [later.localId])
        XCTAssertEqual(details.lostOrderIds, [])
    }

    func testHistoryObserverResetsOnWalletChangeAndStopsReceivingUpdates() throws {
        let observer = SwapHistoryItemsObserver(subscriptionFactory: historyFactory, logger: Logger.shared)
        let first = try saveSwap(tracked: pendingState())
        let loaded = expectation(description: "populated wallet")
        observer.start(for: first.metaId) { records in
            XCTAssertEqual(records, [first.identifier: first])
            loaded.fulfill()
        }
        wait(for: [loaded], timeout: 5)

        let walletId = AccountGenerator.generateMetaAccount().metaId
        var next = expectation(description: "empty wallet")
        var snapshot: [String: SwapHistoryRecord] = [:]
        observer.start(for: walletId) { records in
            XCTAssertTrue(Thread.isMainThread)
            snapshot = records
            next.fulfill()
        }
        wait(for: [next], timeout: 5)
        XCTAssertTrue(snapshot.isEmpty)

        next = expectation(description: "insert")
        var inserted = try saveSwap(tracked: pendingState(), metaId: walletId)
        wait(for: [next], timeout: 5)
        XCTAssertEqual(snapshot, [inserted.identifier: inserted])

        next = expectation(description: "update")
        inserted.amountIn = 99
        try run(historyStore.createSpentAmountSaveWrapper(for: inserted.localId, amountIn: inserted.amountIn))
        wait(for: [next], timeout: 5)
        XCTAssertEqual(snapshot, [inserted.identifier: inserted])

        let peer = SwapHistoryItemsObserver(subscriptionFactory: historyFactory, logger: Logger.shared)
        let ready = expectation(description: "second observer")
        let cleared = expectation(description: "wallet removed")
        peer.start(for: walletId) { records in
            (records.isEmpty ? cleared : ready).fulfill()
        }
        wait(for: [ready], timeout: 5)
        observer.stop()
        try run(historyStore.createWalletRecordsDeleteWrapper(for: [walletId]))
        wait(for: [cleared], timeout: 5)
        peer.stop()
        XCTAssertEqual(snapshot, [inserted.identifier: inserted])
        XCTAssertEqual(try fetchRecord(first.localId), first)
    }

    func testUninterruptedSigningDoesNotRequestStatus() throws {
        let deposit = try makeDeposit()

        XCTAssertNoThrow(try authorize(deposit))
        verify(apiClient, never()).createOrderStatusWrapper(orderId: any(), orderKey: any(), intent: any())
    }

    func testInterruptedSigningRequiresFreshStatusForSameOrder() throws {
        let deposit = try makeDeposit()
        let awaiting = status(of: deposit.record, state: .awaitingDeposit)
        stubStatus(.createWithResult(awaiting))

        XCTAssertNoThrow(try authorize(deposit, interrupted: true))
        verify(apiClient, times(1)).createOrderStatusWrapper(
            orderId: equal(to: awaiting.orderId),
            orderKey: equal(to: deposit.record.order?.orderKey),
            intent: any()
        )

        deposit.center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertThrowsError(try deposit.submissionGuard.check())
    }

    func testInterruptedSigningRejectsExpiredUnknownAndUnavailableOrders() throws {
        let deposit = try makeDeposit()
        for state in [ExchangerOrderState.expired, .confirming, .unknown] {
            let answer = status(of: deposit.record, state: state)
            stubStatus(.createWithResult(answer))
            XCTAssertThrowsError(try authorize(deposit, interrupted: true))
        }

        let unrelated = status(of: deposit.record, state: .awaitingDeposit, orderId: "another-order")
        stubStatus(.createWithResult(unrelated))
        XCTAssertThrowsError(try authorize(deposit, interrupted: true))

        stubStatus(.createWithError(ExchangerApiError.serviceUnavailable))
        XCTAssertThrowsError(try authorize(deposit, interrupted: true))
        verify(apiClient, times(5)).createOrderStatusWrapper(orderId: any(), orderKey: any(), intent: any())
    }

    func testOnlySwapResultWaitsForLiveDepositOutcome() throws {
        enum DepositResolution: CaseIterable {
            case beforeSettlement, afterSettlement, pending, recovered
        }

        for phase in [ExchangerLocalPhase.depositFailed, .handedOff] {
            for resolution in DepositResolution.allCases {
                let outcomes = ExchangerOrderOutcomes()
                var record = makeRecord(metaId: "wallet", tracked: pendingState())
                record.analyticsAmountBucket = "1_to_10"
                record.order?.localPhase = resolution == .recovered ? phase : .depositSigning
                let analytics = ExchangerOrderAnalytics(
                    record: record,
                    payChainAsset: CommissionTestFixtures.chainAsset(0),
                    receiveChainAsset: CommissionTestFixtures.chainAsset(1),
                    outcomes: outcomes
                )
                var order = try XCTUnwrap(record.order)
                let state: ExchangerOrderState = phase == .depositFailed ? .failed : .expired
                order.tracked = order.tracked.merging(status(of: record, state: state), now: now)
                order.tracked.payAmountActual = nil
                XCTAssertEqual(order.hasDepositEvidence, state == .failed)

                if resolution != .recovered { outcomes.begin(record.localId) }
                if resolution == .beforeSettlement {
                    outcomes.resolve(record.localId, phase: phase)
                }

                var events: [String] = []
                analytics.deliverFinalEvents(for: order) { events.append($0.name.rawValue) }

                if resolution == .pending || resolution == .afterSettlement {
                    XCTAssertEqual(events, ["swap_exchanger_order_final"])
                    if resolution == .pending { continue }
                    outcomes.resolve(record.localId, phase: phase)
                }

                let expected = phase == .handedOff ? ["swap_exchanger_order_final", "swap_failed"] :
                    ["swap_exchanger_order_final"]
                XCTAssertEqual(events, expected)

                outcomes.resolve(record.localId, phase: .handedOff)
                XCTAssertEqual(events, expected)
            }
        }
    }

    func testRecoveredOrderUsesPersistedPhaseWithoutLiveExecution() {
        let outcomes = ExchangerOrderOutcomes()
        for phase in [ExchangerLocalPhase.depositSigning, .handedOff, .depositFailed] {
            var resolved: ExchangerLocalPhase?
            outcomes.settle(UUID(), persisted: phase) { resolved = $0 }
            XCTAssertEqual(resolved, phase)
        }
    }

    func testPollDuringSigningRevokesDepositEvenIfStaleRecordReturns() throws {
        let deposit = try makeDeposit()
        let answer = status(of: deposit.record, state: .expired)
        stubStatus(.createWithResult(answer))

        deposit.tracker.activate()
        drain()
        deposit.tracker.register(deposit.record)

        XCTAssertThrowsError(try authorize(deposit))
        XCTAssertThrowsError(try deposit.submissionGuard.check())
    }

    func testOrderDescriptionRedactsOrderId() throws {
        let order = try XCTUnwrap(makeRecord(metaId: "wallet", tracked: pendingState()).order)

        XCTAssertFalse("\(order)".contains(order.orderId))
        XCTAssertFalse(String(reflecting: order).contains(order.orderId))
    }
}

private extension ExchangerOrderTrackerTests {
    struct Deposit {
        let record: SwapHistoryRecord
        let tracker: ExchangerOrderTracker
        let center: NotificationCenter
        let submissionGuard: TransactionSubmissionGuard
    }

    func makeDeposit() throws -> Deposit {
        var record = makeRecord(metaId: "wallet", tracked: pendingState())
        record.order?.localPhase = .depositSigning
        record.order?.depositTxHash = nil
        try run(historyStore.createSaveWrapper(for: record))
        let tracker = makeTracker()
        tracker.register(record)

        let center = NotificationCenter()
        let authorization = ExchangerDepositAuthorization(
            orderId: try XCTUnwrap(record.order?.orderId),
            recordId: record.localId,
            tracker: tracker,
            notificationCenter: center
        )

        return Deposit(record: record, tracker: tracker, center: center, submissionGuard: authorization.submissionGuard)
    }

    func authorize(_ deposit: Deposit, interrupted: Bool = false) throws {
        let signing = ClosureOperation<String> {
            if interrupted {
                deposit.center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
            }

            return "signed"
        }

        let verified = deposit.submissionGuard.verifying(
            CompoundOperationWrapper(targetOperation: signing),
            operationQueue: operationQueue
        )

        operationQueue.addOperations(verified.allOperations, waitUntilFinished: true)
        _ = try verified.targetOperation.extractNoCancellableResultData()
    }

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
            when(stub.createOrderStatusWrapper(orderId: any(), orderKey: any(), intent: any())).then { _ in wrapper() }
        }
    }

    func makeHistory(
        for metaId: MetaAccountModel.Id,
        recordId: UUID? = nil,
        tracker: ExchangerOrderTracker,
        output: HistoryOutput
    ) -> SwapHistoryInteractor {
        let asset = ChainModelGenerator.generateAssetWithId(0, priceId: "dot")
        let chain = ChainModelGenerator.generateChain(assets: [asset], defaultChainId: "hydration", addressPrefix: 0)
        let prices = PriceProviderFactoryStub()
        prices.priceHistoryProvider = AnySingleValueProvider(SingleValueProvider<PriceHistory>(
            targetIdentifier: "dot",
            source: AnySingleValueProviderSource(fetch: {
                .createWithResult(PriceHistory(currencyId: Currency.usd.id, items: []))
            }),
            repository: AnyDataProviderRepository(DataProviderRepositoryStub<SingleValueProviderObject>(models: [])),
            updateTrigger: DataProviderEventTrigger.onAddObserver,
            serialSyncQueue: .main
        ))
        let interactor = SwapHistoryInteractor(
            recordId: recordId,
            itemsObserver: SwapHistoryItemsObserver(subscriptionFactory: historyFactory, logger: Logger.shared),
            orderTracker: tracker,
            chainRegistry: MockChainRegistryProtocol().applyDefault(for: [chain]),
            priceLocalSubscriptionFactory: prices,
            metaId: metaId,
            currencyManager: CurrencyManagerStub()
        )
        interactor.presenter = output
        return interactor
    }

    func saveSwap(
        tracked: ExchangerOrderTrackedState,
        metaId: MetaAccountModel.Id = AccountGenerator.generateMetaAccount().metaId
    ) throws -> SwapHistoryRecord {
        let record = makeRecord(metaId: metaId, tracked: tracked)
        try run(historyStore.createSaveWrapper(for: record))

        return record
    }

    func fetchRecord(_ localId: UUID) throws -> SwapHistoryRecord? {
        try run(historyStore.createRecordWrapper(for: localId))
    }

    func run<T>(_ wrapper: CompoundOperationWrapper<T>) throws -> T {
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
                orderKey: ExchangerApiExamples.orderCredential,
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

    func status(
        of record: SwapHistoryRecord,
        state: ExchangerOrderState,
        orderId: String? = nil
    ) -> ExchangerOrderStatus {
        ExchangerOrderStatus(
            orderId: orderId ?? record.order?.orderId ?? "",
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

private final class HistoryOutput: SwapHistoryInteractorOutputProtocol {
    let priceLoaded = XCTestExpectation(description: "History price loaded")
    private var onRecords: (([SwapHistoryRecord]) -> Void)?
    private(set) var lostOrderIds = Set<UUID>()

    func expectRecords(_ expected: [SwapHistoryRecord]) -> XCTestExpectation {
        let expectation = XCTestExpectation(description: "history records")
        onRecords = { records in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(records, expected)
            expectation.fulfill()
        }
        return expectation
    }

    func didReceive(model: SwapHistoryModel) {
        onRecords?(model.records)
    }

    func didReceive(prices: SwapHistoryPrices) {
        if prices.calculators["dot"] != nil {
            priceLoaded.fulfill()
        }
    }

    func didReceive(lostOrderIds: Set<UUID>) {
        self.lostOrderIds = lostOrderIds
    }
}
