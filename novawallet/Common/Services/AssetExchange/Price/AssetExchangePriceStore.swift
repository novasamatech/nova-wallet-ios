import Foundation
import Operation_iOS

final class AssetExchangePriceStore {
    private let prices: Observable<[ChainAssetId: PriceData]>
    @Atomic(defaultValue: [:]) private var store: [ChainAssetId: PriceData]

    init(assetListObservable: AssetListModelObservable, updateQueue: DispatchQueue? = nil) {
        let initialPrices = (try? assetListObservable.state.value.priceResult?.get()) ?? [:]
        prices = Observable(state: initialPrices)
        store = initialPrices

        assetListObservable.addObserver(
            with: self,
            queue: updateQueue
        ) { [weak self] _, newState in
            let newPrices = (try? newState.value.priceResult?.get()) ?? [:]
            self?.store = newPrices
            dispatchInQueueWhenPossible(.main) {
                self?.prices.state = newPrices
            }
        }
    }
}

extension AssetExchangePriceStore: AssetExchangePriceStoring {
    func observePrices(for owner: AnyObject, onChange: @escaping () -> Void) {
        prices.addObserver(with: owner, queue: .main) { _, _ in
            onChange()
        }
    }

    func fetchPrice(for chainAssetId: ChainAssetId) -> PriceData? {
        store[chainAssetId]
    }

    func getCurrencyId() -> Int? {
        store.values.first?.currencyId
    }
}
