import Foundation

protocol AssetExchangePriceStoring {
    func observePrices(for owner: AnyObject, onChange: @escaping () -> Void)
    func getCurrencyId() -> Int?
    func fetchPrice(for chainAssetId: ChainAssetId) -> PriceData?
}

extension AssetExchangePriceStoring {
    func displayPrice(for chainAssetId: ChainAssetId) -> PriceData? {
        guard let price = fetchPrice(for: chainAssetId), price.hasPositiveRate else { return nil }

        return price
    }
}
