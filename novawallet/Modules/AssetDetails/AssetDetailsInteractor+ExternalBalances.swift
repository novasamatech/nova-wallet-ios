import Foundation
import Operation_iOS

extension AssetDetailsInteractor {
    func setupExternalBalanceSubscription() {
        updateExternalBalanceSubscription(for: chainAsset.chain)

        // The pool stake is not synced while the network is in light sync, and the chain this screen was
        // opened with does not change. So the network is watched until it gets to full sync, no longer.
        awaitsFullSync = chainAsset.chain.isLightSyncMode
    }

    // The registry keeps a subscriber until it is told to drop it, a deallocated one included. So the
    // network is watched only while the screen is shown: the screen tells when it appears and when it goes
    // away. A subscriber gets the current chains at once, so nothing is missed in between.
    func watchChainUntilFullSync() {
        guard awaitsFullSync else {
            return
        }

        let chainId = chainAsset.chain.chainId

        chainRegistry.chainsSubscribe(
            self,
            runningInQueue: .main,
            filterStrategy: .chainId(chainId)
        ) { [weak self] changes in
            let chains: [ChainModel] = changes.allChangedItems()

            guard
                let self,
                awaitsFullSync,
                let chain = chains.first(where: { $0.chainId == chainId }),
                chain.isFullSyncMode else {
                return
            }

            awaitsFullSync = false
            chainRegistry.chainsUnsubscribe(self)

            updateExternalBalanceSubscription(for: chain)
        }
    }

    func stopWatchingChain() {
        guard awaitsFullSync else {
            return
        }

        chainRegistry.chainsUnsubscribe(self)
    }
}

private extension AssetDetailsInteractor {
    // A provider keeps the sync services it was created with, so a change of what the token has needs a new one
    func updateExternalBalanceSubscription(for chain: ChainModel) {
        guard let accountId, let asset = chain.asset(for: chainAsset.asset.assetId) else {
            return
        }

        let currentChainAsset = ChainAsset(chain: chain, asset: asset)
        let sources = currentChainAsset.externalBalanceSources

        guard sources != externalBalanceSources else {
            return
        }

        externalBalanceSources = sources

        externalBalanceSubscription?.removeObserver(self)
        externalBalanceSubscription = nil

        if !sources.isEmpty {
            externalBalanceSubscription = subscribeToExternalAssetBalancesProvider(
                for: accountId,
                chainAsset: currentChainAsset
            )
        }
    }
}

// MARK: ExternalAssetBalanceSubscriber

extension AssetDetailsInteractor: ExternalAssetBalanceSubscriber, ExternalAssetBalanceSubscriptionHandler {
    func handleExternalAssetBalances(
        result: Result<[DataProviderChange<ExternalAssetBalance>], Error>,
        accountId _: AccountId,
        chainAsset _: ChainAsset
    ) {
        switch result {
        case let .success(externalBalanceChanges):
            presenter?.didReceive(externalBalanceChanges: externalBalanceChanges)
        case let .failure(error):
            presenter?.didReceive(error: .externalBalances(error))
        }
    }
}
