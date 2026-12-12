import Foundation
import Operation_iOS

struct SwapHistoryModel {
    let records: [SwapHistoryRecord]
    let chains: [ChainModel.Id: ChainModel]
}

final class SwapHistoryInteractor: AnyProviderAutoCleaning {
    weak var presenter: SwapHistoryInteractorOutputProtocol?

    let recordId: UUID?
    let itemsObserver: SwapHistoryItemsObserving
    let orderTracker: ExchangerOrderTracking
    let chainRegistry: ChainRegistryProtocol
    let metaId: MetaAccountModel.Id
    let priceLocalSubscriptionFactory: PriceProviderFactoryProtocol

    private var priceProvider: StreamableProvider<PriceData>?
    private var prices: [String: PriceData] = [:]
    private var connectionRecordIds: Set<UUID> = []
    private var lostOrderIds: Set<UUID>?

    init(
        recordId: UUID? = nil,
        itemsObserver: SwapHistoryItemsObserving,
        orderTracker: ExchangerOrderTracking,
        chainRegistry: ChainRegistryProtocol,
        metaId: MetaAccountModel.Id,
        priceLocalSubscriptionFactory: PriceProviderFactoryProtocol,
        currencyManager: CurrencyManagerProtocol
    ) {
        self.recordId = recordId
        self.itemsObserver = itemsObserver
        self.orderTracker = orderTracker
        self.chainRegistry = chainRegistry
        self.metaId = metaId
        self.priceLocalSubscriptionFactory = priceLocalSubscriptionFactory
        self.currencyManager = currencyManager
    }

    deinit {
        itemsObserver.stop()
        orderTracker.stopObserving(by: self)
        orderTracker.lostConnectionOrders.removeObserver(by: self)
    }
}

private extension SwapHistoryInteractor {
    func handle(records: [SwapHistoryRecord]) {
        let chainIds = records.reduce(into: Set<ChainModel.Id>()) { $0.formUnion($1.balanceChainIds) }
        let chains = chainIds.reduce(into: [ChainModel.Id: ChainModel]()) { $0[$1] = chainRegistry.getChain(for: $1) }

        let pendingRecords = records.filter { record in
            (recordId == nil || record.localId == recordId) && record.order.map { !$0.state.isFinal } ?? false
        }

        pendingRecords.forEach { orderTracker.observe($0.localId, by: self) }

        connectionRecordIds = Set(
            pendingRecords.filter { $0.order?.isDepositProvenAbsent != true }.map(\.localId)
        )

        presenter?.didReceive(model: SwapHistoryModel(records: records, chains: chains))
        provideLostOrders()
    }

    func provideLostOrders() {
        let lostIds = orderTracker.lostConnectionOrders.state.intersection(connectionRecordIds)

        guard lostIds != lostOrderIds else {
            return
        }

        lostOrderIds = lostIds
        presenter?.didReceive(lostOrderIds: lostIds)
    }

    func providePrices() {
        let suffixLength = "-\(selectedCurrency.id)".count

        presenter?.didReceive(prices: prices.values.reduce(into: [:]) {
            $0[String($1.identifier.dropLast(suffixLength))] = $1
        })
    }

    func subscribePrices() {
        clear(streamableProvider: &priceProvider)
        priceProvider = subscribeAllPrices(currency: selectedCurrency)
    }
}

extension SwapHistoryInteractor: SwapHistoryInteractorInputProtocol {
    func setup() {
        orderTracker.lostConnectionOrders.addObserver(with: self, queue: .main) { [weak self] _, _ in
            self?.provideLostOrders()
        }

        itemsObserver.start(for: metaId) { [weak self] records in
            self?.handle(records: records)
        }

        subscribePrices()
    }
}

extension SwapHistoryInteractor: PriceLocalStorageSubscriber, PriceLocalSubscriptionHandler {
    func handleAllPrices(result: Result<[DataProviderChange<PriceData>], Error>) {
        guard case let .success(changes) = result else {
            return
        }

        let currencySuffix = "-\(selectedCurrency.id)"
        prices = changes.filter { $0.identifier.hasSuffix(currencySuffix) }.mergeToDict(prices)
        providePrices()
    }
}

extension SwapHistoryInteractor: SelectedCurrencyDepending {
    func applyCurrency() {
        guard priceProvider != nil else {
            return
        }

        prices = [:]
        providePrices()
        subscribePrices()
    }
}
