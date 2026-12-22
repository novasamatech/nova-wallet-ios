import XCTest
import NovaAuth
import Operation_iOS
@testable import novawallet

final class SwapHistoryInteractorTests: XCTestCase {
    private let items = HistoryItemsStub()
    private let factory = PriceProviderFactoryStub()
    private let currencyManager = CurrencyManagerStub()
    private let output = HistoryOutput()
    private weak var weakInteractor: SwapHistoryInteractor?

    func testClosingPopulatedHistoryReleasesInteractor() {
        assertCanCloseHistory(showDetails: false)
    }

    func testClosingOrderDetailsReleasesInteractor() {
        assertCanCloseHistory(showDetails: true)
    }

    func testRemovingLastPricedRecordClearsPrices() {
        // given
        let interactor = makeInteractor()
        waitForPrices { interactor.setup() }

        // when
        withExtendedLifetime(interactor) {
            items.onChange?([:])
        }

        // then
        XCTAssertEqual(output.prices?.calculators.count, 0)
    }

    func testChangingCurrencyReplacesPrices() {
        // given
        let interactor = makeInteractor()
        waitForPrices { interactor.setup() }

        // when
        currencyManager.selectedCurrency = Currency(
            id: 1, code: "EUR", name: "Euro", symbol: "€", category: .fiat, isPopular: true, coingeckoId: "eur"
        )
        waitForPrices { interactor.applyCurrency() }

        // then
        XCTAssertEqual(factory.historyRequests.map(\.priceId), ["dot", "dot"])
        XCTAssertEqual(factory.historyRequests.map(\.currency), [.usd, currencyManager.selectedCurrency])
        XCTAssertEqual(output.prices?.currencyId, currencyManager.selectedCurrency.id)
        XCTAssertEqual(output.prices?.calculators["dot"]?.history.currencyId, 1)
    }

    func testClosingDetailsDuringRegistrationKeepsSharedListSubscribed() {
        // given
        let registrations = expectation(description: "Both pending subscriptions register")
        registrations.expectedFulfillmentCount = 2
        let trigger = HistoryRegistrationTrigger { registrations.fulfill() }
        let provider = SingleValueProvider<PriceHistory>(
            targetIdentifier: "dot",
            source: AnySingleValueProviderSource(fetch: {
                .createWithResult(PriceHistory(currencyId: Currency.usd.id, items: []))
            }),
            repository: AnyDataProviderRepository(DataProviderRepositoryStub<SingleValueProviderObject>(models: [])),
            updateTrigger: trigger,
            serialSyncQueue: .main
        )
        factory.priceHistoryProvider = AnySingleValueProvider(provider)
        let list = makeInteractor()
        let received = expectation(description: "The list still receives historical prices")
        output.onPrices = { received.fulfill() }
        let detailOutput = HistoryOutput()
        let detailItems = HistoryItemsStub()
        var details: SwapHistoryInteractor? = makeInteractor(showDetails: true, source: detailItems)
        details?.presenter = detailOutput
        weakInteractor = details

        // when
        list.setup()
        details?.setup()
        details = nil
        XCTAssertNil(weakInteractor)
        XCTAssertNil(detailItems.onChange)
        XCTAssertEqual(factory.historyRequests.map(\.priceId), ["dot", "dot"])

        // then
        withExtendedLifetime(list) {
            wait(for: [registrations], timeout: Constants.defaultExpectationDuration)
            provider.refresh()
            wait(for: [received], timeout: Constants.defaultExpectationDuration)
            XCTAssertEqual(trigger.observers.compactMap(\.target).count, 1)
            XCTAssertNotNil(items.onChange)
            XCTAssertEqual(output.prices?.calculators["dot"]?.history.currencyId, Currency.usd.id)
            XCTAssertNil(detailOutput.prices?.calculators["dot"])
        }
    }
}

private extension SwapHistoryInteractorTests {
    func assertCanCloseHistory(showDetails: Bool) {
        // given
        var interactor: SwapHistoryInteractor? = makeInteractor(showDetails: showDetails)
        weakInteractor = interactor
        waitForPrices { interactor?.setup() }

        // when
        interactor = nil

        // then
        XCTAssertNil(weakInteractor)
        XCTAssertNil(items.onChange)
    }

    func waitForPrices(_ action: () -> Void) {
        let history = PriceHistory(currencyId: currencyManager.selectedCurrency.id, items: [])
        // Keep removal queued until teardown returns, so an escaping observer in deinit fails deterministically.
        let provider = SingleValueProvider<PriceHistory>(
            targetIdentifier: "dot",
            source: AnySingleValueProviderSource(fetch: { .createWithResult(history) }),
            repository: AnyDataProviderRepository(DataProviderRepositoryStub<SingleValueProviderObject>(models: [])),
            updateTrigger: DataProviderEventTrigger.onAddObserver,
            serialSyncQueue: .main
        )
        factory.priceHistoryProvider = AnySingleValueProvider(provider)
        let received = expectation(description: "Price history delivered")
        output.onPrices = { received.fulfill() }
        action()
        wait(for: [received], timeout: Constants.defaultExpectationDuration)
        output.onPrices = nil
    }

    func makeInteractor(showDetails: Bool = false, source: HistoryItemsStub? = nil) -> SwapHistoryInteractor {
        let items = source ?? self.items
        let asset = ChainModelGenerator.generateAssetWithId(0, priceId: "dot")
        let chain = ChainModelGenerator.generateChain(assets: [asset], defaultChainId: "relay", addressPrefix: 0)
        let interactor = SwapHistoryInteractor(
            recordId: showDetails ? items.record.localId : nil,
            itemsObserver: items,
            orderTracker: OrderTrackerStub(),
            chainRegistry: MockChainRegistryProtocol().applyDefault(for: [chain]),
            priceLocalSubscriptionFactory: factory,
            metaId: items.record.metaId,
            currencyManager: currencyManager
        )
        interactor.presenter = output
        return interactor
    }
}

private final class HistoryRegistrationTrigger: DataProviderTriggerProtocol {
    weak var delegate: DataProviderTriggerDelegate?
    private(set) var observers: [WeakWrapper] = []
    let onRegistration: () -> Void

    init(onRegistration: @escaping () -> Void) {
        self.onRegistration = onRegistration
    }

    func receive(event: DataProviderEvent) {
        if case let .addObserver(observer) = event {
            observers.append(WeakWrapper(target: observer))
            onRegistration()
        }
    }
}

private final class HistoryItemsStub: SwapHistoryItemsObserving {
    let record = SwapHistoryRecord(
        localId: UUID(),
        metaId: "wallet",
        createdAt: Date(),
        payChainAssetId: ChainAssetId(chainId: "other", assetId: 0),
        receiveChainAssetId: ChainAssetId(chainId: "relay", assetId: 0),
        feeChainAssetId: ChainAssetId(chainId: "other", assetId: 0),
        amountIn: 1,
        amountOutEstimate: 1,
        routeKind: .onChain,
        status: .completed,
        legs: []
    )
    var onChange: (([String: SwapHistoryRecord]) -> Void)?

    func start(for _: MetaAccountModel.Id, onChange: @escaping ([String: SwapHistoryRecord]) -> Void) {
        self.onChange = onChange
        onChange([record.identifier: record])
    }

    func stop() {
        onChange = nil
    }
}

private final class HistoryOutput: SwapHistoryInteractorOutputProtocol {
    var prices: SwapHistoryPrices?
    var onPrices: (() -> Void)?

    func didReceive(prices: SwapHistoryPrices) {
        self.prices = prices
        if prices.calculators["dot"] != nil {
            onPrices?()
        }
    }

    func didReceive(model _: SwapHistoryModel) {}
    func didReceive(lostOrderIds _: Set<UUID>) {}
}

private final class OrderTrackerStub: ExchangerOrderTracking {
    let lostConnectionOrders = Observable<Set<UUID>>(state: [])

    func activate() {}
    func register(_: SwapHistoryRecord) {}

    func createOrderStatusWrapper(
        for _: UUID,
        orderId _: String,
        intent _: NovaAuthDemandIntent
    ) -> CompoundOperationWrapper<ExchangerOrderStatus> {
        .createWithError(ExchangerApiError.orderNotFound)
    }

    func isAwaitingDeposit(for _: UUID, orderId _: String) -> Bool { false }
    func observe(_: UUID, by _: AnyObject) {}
    func stopObserving(by _: AnyObject) {}
}
