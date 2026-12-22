import Foundation
import Operation_iOS

struct SwapHistoryModel {
    let records: [SwapHistoryRecord]
    let chains: [ChainModel.Id: ChainModel]
}

final class SwapHistoryInteractor {
    weak var presenter: SwapHistoryInteractorOutputProtocol?

    let recordId: UUID?
    let itemsObserver: SwapHistoryItemsObserving
    let orderTracker: ExchangerOrderTracking
    let chainRegistry: ChainRegistryProtocol
    let priceLocalSubscriptionFactory: PriceProviderFactoryProtocol
    let metaId: MetaAccountModel.Id

    private var subscriptions: [AssetModel.PriceId: SwapHistoryPriceSubscription] = [:]
    private var connectionRecordIds: Set<UUID> = []
    private var lostOrderIds: Set<UUID>?

    init(
        recordId: UUID? = nil,
        itemsObserver: SwapHistoryItemsObserving,
        orderTracker: ExchangerOrderTracking,
        chainRegistry: ChainRegistryProtocol,
        priceLocalSubscriptionFactory: PriceProviderFactoryProtocol,
        metaId: MetaAccountModel.Id,
        currencyManager: CurrencyManagerProtocol
    ) {
        self.recordId = recordId
        self.itemsObserver = itemsObserver
        self.orderTracker = orderTracker
        self.chainRegistry = chainRegistry
        self.priceLocalSubscriptionFactory = priceLocalSubscriptionFactory
        self.metaId = metaId
        self.currencyManager = currencyManager
    }

    deinit {
        itemsObserver.stop()
        orderTracker.stopObserving(by: self)
        orderTracker.lostConnectionOrders.removeObserver(by: self)
    }
}

private extension SwapHistoryInteractor {
    func handle(records allRecords: [String: SwapHistoryRecord]) {
        let records = if let recordId {
            allRecords[recordId.uuidString].map { [$0] } ?? []
        } else {
            allRecords.values.sorted { $0.createdAt > $1.createdAt }
        }

        let chainIds = records.reduce(into: Set<ChainModel.Id>()) { $0.formUnion($1.balanceChainIds) }
        let chains = chainIds.reduce(into: [ChainModel.Id: ChainModel]()) { $0[$1] = chainRegistry.getChain(for: $1) }

        let pendingRecords = records.filter { record in
            record.order.map { !$0.state.isFinal } ?? false
        }

        pendingRecords.forEach { orderTracker.observe($0.localId, by: self) }

        connectionRecordIds = Set(
            pendingRecords.filter { $0.order?.isDepositProvenAbsent != true }.map(\.localId)
        )

        updateSubscriptions(for: priceIds(for: records, chains: chains))
        presenter?.didReceive(model: SwapHistoryModel(records: records, chains: chains))
        provideLostOrders()
    }

    func priceIds(for records: [SwapHistoryRecord], chains: [ChainModel.Id: ChainModel]) -> Set<AssetModel.PriceId> {
        var assets = Set<ChainAssetId>()

        for record in records {
            if recordId == nil {
                assets.insert(record.status == .completed ? record.receiveChainAssetId : record.payChainAssetId)
            } else {
                assets.formUnion([record.payChainAssetId, record.receiveChainAssetId])

                if record.networkFee != nil {
                    assets.insert(record.feeChainAssetId)
                }

                if record.status == .refunded, let order = record.order {
                    assets.insert(order.payAsset)
                }
            }
        }

        return Set(assets.compactMap { chains[$0.chainId]?.chainAsset(for: $0.assetId)?.asset.priceId })
    }

    func updateSubscriptions(for priceIds: Set<AssetModel.PriceId>) {
        let removed = Set(subscriptions.keys).subtracting(priceIds)

        for priceId in removed {
            subscriptions[priceId] = nil
        }

        if !removed.isEmpty {
            providePrices()
        }

        for priceId in priceIds where subscriptions[priceId] == nil {
            subscriptions[priceId] = SwapHistoryPriceSubscription(
                factory: priceLocalSubscriptionFactory,
                priceId: priceId,
                currency: selectedCurrency
            ) { [weak self] in
                self?.providePrices()
            }
        }
    }

    func providePrices() {
        let prices = SwapHistoryPrices(
            currencyId: selectedCurrency.id,
            calculators: subscriptions.compactMapValues(\.calculator)
        )

        presenter?.didReceive(prices: prices)
    }

    func provideLostOrders() {
        let lostIds = orderTracker.lostConnectionOrders.state.intersection(connectionRecordIds)

        guard lostIds != lostOrderIds else {
            return
        }

        lostOrderIds = lostIds
        presenter?.didReceive(lostOrderIds: lostIds)
    }
}

extension SwapHistoryInteractor: SwapHistoryInteractorInputProtocol {
    func setup() {
        providePrices()

        orderTracker.lostConnectionOrders.addObserver(with: self, queue: .main) { [weak self] _, _ in
            self?.provideLostOrders()
        }

        itemsObserver.start(for: metaId) { [weak self] records in
            self?.handle(records: records)
        }
    }
}

extension SwapHistoryInteractor: SelectedCurrencyDepending {
    func applyCurrency() {
        let priceIds = Set(subscriptions.keys)
        subscriptions.removeAll()
        providePrices()
        updateSubscriptions(for: priceIds)
    }
}

private final class SwapHistoryPriceSubscription: PriceLocalStorageSubscriber, PriceLocalSubscriptionHandler {
    let priceLocalSubscriptionFactory: PriceProviderFactoryProtocol
    private let onChange: () -> Void
    // SingleValueProvider stores observers weakly. Its async removeObserver would retain self past deinit.
    private var provider: AnySingleValueProvider<PriceHistory>?
    private(set) var calculator: TokenPriceCalculator?

    init(
        factory: PriceProviderFactoryProtocol,
        priceId: AssetModel.PriceId,
        currency: Currency,
        onChange: @escaping () -> Void
    ) {
        priceLocalSubscriptionFactory = factory
        self.onChange = onChange
        provider = subscribeToPriceHistory(for: priceId, currency: currency)
    }

    func handlePriceHistory(result: Result<PriceHistory?, Error>, priceId _: AssetModel.PriceId) {
        guard case let .success(history) = result else {
            return
        }

        calculator = history.map { TokenPriceCalculator(history: $0) }
        onChange()
    }
}
