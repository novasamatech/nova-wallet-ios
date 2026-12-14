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
    let metaId: MetaAccountModel.Id

    private var connectionRecordIds: Set<UUID> = []
    private var lostOrderIds: Set<UUID>?

    init(
        recordId: UUID? = nil,
        itemsObserver: SwapHistoryItemsObserving,
        orderTracker: ExchangerOrderTracking,
        chainRegistry: ChainRegistryProtocol,
        metaId: MetaAccountModel.Id,
        currencyManager: CurrencyManagerProtocol
    ) {
        self.recordId = recordId
        self.itemsObserver = itemsObserver
        self.orderTracker = orderTracker
        self.chainRegistry = chainRegistry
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
}

extension SwapHistoryInteractor: SwapHistoryInteractorInputProtocol {
    func setup() {
        presenter?.didReceive(currencyId: selectedCurrency.id)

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
        presenter?.didReceive(currencyId: selectedCurrency.id)
    }
}
