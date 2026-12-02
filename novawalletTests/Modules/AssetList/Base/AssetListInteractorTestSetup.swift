import Foundation
@testable import novawallet
import Operation_iOS

/// The base interactor of the Assets list over in-memory storage, without a chain subscription: a test feeds
/// chains, visibility rows and balances into it directly.
enum AssetListInteractorTestSetup {
    static func makeInteractor(
        provider: DefaultAssetsProviding,
        externalBalancesFactory: ExternalBalanceLocalSubscriptionFactoryProtocol = EmptyExternalBalancesFactory()
    ) -> VisibilityRecordingInteractor {
        let queue = OperationQueue()
        let storage = UserDataStorageTestFacade()
        let settings = SelectedWalletSettings(storageFacade: storage, operationQueue: queue)
        settings.internalValue = AccountGenerator.generateMetaAccount(generatingChainAccounts: 0)
        let registry = MockChainRegistryProtocol().applyDefault(for: [])

        return VisibilityRecordingInteractor(
            selectedWalletSettings: settings,
            chainRegistry: registry,
            walletLocalSubscriptionFactory: WalletLocalSubscriptionFactoryStub(),
            externalBalancesSubscriptionFactory: externalBalancesFactory,
            priceLocalSubscriptionFactory: PriceProviderFactoryStub(),
            assetVisibilitySubscriptionFactory: AssetVisibilityLocalSubscriptionFactory(
                chainRegistry: registry,
                storageFacade: storage,
                operationManager: OperationManager(operationQueue: queue),
                logger: Logger.shared
            ),
            defaultAssetsProvider: provider,
            operationQueue: queue,
            currencyManager: CurrencyManagerStub()
        )
    }
}

final class VisibilityRecordingInteractor: AssetListBaseInteractor {
    var onVisibility: (() -> Void)?

    override func subscribeChains() {}

    override func didResolveVisibility(hasHiddenAssets _: Bool) {
        onVisibility?()
    }
}

struct AssetListDefaultsStub: DefaultAssetsProviding {
    let cached: DefaultAssetsList?
    let remote: Result<DefaultAssetsList, Error>

    var cachedDefaultAssets: DefaultAssetsList? { cached }

    func createDefaultAssetsWrapper() -> CompoundOperationWrapper<DefaultAssetsList> {
        if let cached { return .createWithResult(cached) }
        return createRefreshDefaultAssetsWrapper()
    }

    func createRefreshDefaultAssetsWrapper() -> CompoundOperationWrapper<DefaultAssetsList> {
        CompoundOperationWrapper(targetOperation: ClosureOperation { try remote.get() })
    }
}

struct EmptyExternalBalancesFactory: ExternalBalanceLocalSubscriptionFactoryProtocol {
    func getExternalAssetBalanceProvider(
        for _: AccountId,
        chainAsset _: ChainAsset
    ) -> StreamableProvider<ExternalAssetBalance>? { nil }

    func getAllExternalAssetBalanceProvider() -> StreamableProvider<ExternalAssetBalance>? { nil }
}
