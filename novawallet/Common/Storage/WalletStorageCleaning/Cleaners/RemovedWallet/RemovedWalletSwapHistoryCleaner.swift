import Foundation
import Operation_iOS

final class RemovedWalletSwapHistoryCleaner {
    private let store: SwapHistoryStoreProtocol

    init(store: SwapHistoryStoreProtocol) {
        self.store = store
    }
}

// MARK: WalletStorageCleaning

extension RemovedWalletSwapHistoryCleaner: WalletStorageCleaning {
    func cleanStorage(
        using providers: WalletStorageCleaningProviders
    ) -> CompoundOperationWrapper<Void> {
        let removedWalletsIds = Set(
            providers.changesProvider()
                .filter { $0.isDeletion }
                .map(\.identifier)
        )

        guard !removedWalletsIds.isEmpty else {
            return .createWithResult(())
        }

        return store.createWalletRecordsDeleteWrapper(for: removedWalletsIds)
    }
}
