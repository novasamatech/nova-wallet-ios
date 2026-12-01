import Foundation

extension TransactionHistoryLocalFilterFactory {
    static func createFromKnownProviders(
        for chainAsset: ChainAsset,
        chainRegistry: ChainRegistryProtocol,
        poolFiltersProvider: TransactionHistoryFilterProviderProtocol,
        operationQueue: OperationQueue,
        logger: LoggerProtocol
    ) -> TransactionHistoryLocalFilterFactory {
        TransactionHistoryLocalFilterFactory(
            providers: [
                ConstantHistoryFiltersProvider(filters: [TransactionHistoryPhishingFilter()]),
                poolFiltersProvider,
                MythosHistoryFiltersProvider(
                    chainAsset: chainAsset,
                    chainRegistry: chainRegistry,
                    operationQueue: operationQueue
                ),
                HydrationSwapHistoryFiltersProvider(chainAsset: chainAsset),
                AssetHubSwapHistoryFiltersProvider(chainAsset: chainAsset, logger: logger),
                SubtensorHistoryFiltersProvider(chainAsset: chainAsset, logger: logger)
            ],
            logger: logger
        )
    }
}
