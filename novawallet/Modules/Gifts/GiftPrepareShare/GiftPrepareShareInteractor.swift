import Foundation
import BigInt
import Operation_iOS

final class GiftPrepareShareInteractor {
    weak var presenter: GiftPrepareShareInteractorOutputProtocol?

    let coordinator: EvmGiftSpendCoordinator
    let giftId: GiftModel.Id
    let selectedWallet: MetaAccountModel
    let reclaimWrapperFactory: GiftReclaimWrapperFactoryProtocol
    let giftSecretsManager: GiftSecretsProvidingProtocol
    let giftRepository: AnyDataProviderRepository<GiftModel>
    let statusTracker: GiftsStatusTrackerProtocol?
    let giftsLocalSubscriptionFactory: GiftsLocalSubscriptionFactoryProtocol
    let chainRegistry: ChainRegistryProtocol
    let operationQueue: OperationQueue

    let logger: LoggerProtocol

    private let quoteCall = CancellableCallStore()
    private var giftsProvider: StreamableProvider<GiftModel>?

    init(
        coordinator: EvmGiftSpendCoordinator,
        selectedWallet: MetaAccountModel,
        giftRepository: AnyDataProviderRepository<GiftModel>,
        giftsLocalSubscriptionFactory: GiftsLocalSubscriptionFactoryProtocol,
        statusTracker: GiftsStatusTrackerProtocol?,
        reclaimWrapperFactory: GiftReclaimWrapperFactoryProtocol,
        giftSecretsManager: GiftSecretsManagerProtocol,
        chainRegistry: ChainRegistryProtocol,
        giftId: GiftModel.Id,
        operationQueue: OperationQueue,
        logger: LoggerProtocol
    ) {
        self.coordinator = coordinator
        self.selectedWallet = selectedWallet
        self.giftRepository = giftRepository
        self.giftsLocalSubscriptionFactory = giftsLocalSubscriptionFactory
        self.statusTracker = statusTracker
        self.reclaimWrapperFactory = reclaimWrapperFactory
        self.giftSecretsManager = giftSecretsManager
        self.chainRegistry = chainRegistry
        self.giftId = giftId
        self.operationQueue = operationQueue
        self.logger = logger
    }

    deinit {
        clear(streamableProvider: &giftsProvider)
        quoteCall.cancel()
    }
}

// MARK: - Private

private extension GiftPrepareShareInteractor {
    func fetchSharingPayload(gift: GiftModel, chainAsset: ChainAsset) {
        let info = GiftSecretKeyInfo(
            accountId: gift.giftAccountId,
            ethereumBased: chainAsset.chain.isEthereumBased
        )
        let operation: BaseOperation<GiftSecrets> = giftSecretsManager.getSecrets(for: info)

        execute(
            operation: operation,
            inOperationQueue: operationQueue,
            backingCallIn: quoteCall,
            runningCallbackIn: .main
        ) { [weak self] result in
            guard let self else { return }

            switch result {
            case let .success(secrets):
                do {
                    if chainAsset.asset.isAnyEvm {
                        try coordinator.validateSharing(for: EvmGiftSpendKey(gift))
                    }

                    let payload = createSharingPayload(with: secrets, chainAsset: chainAsset)
                    presenter?.didReceive(payload)
                } catch {
                    presenter?.didFailShare(error)
                }
            case let .failure(error):
                presenter?.didFailShare(error)
            }
        }
    }

    func createSharingPayload(
        with secrets: GiftSecrets,
        chainAsset: ChainAsset
    ) -> GiftSharingPayload {
        let chainId = chainAsset.chainAssetId.chainId.split(by: .colon).last ?? ""

        return GiftSharingPayload(
            seed: secrets.seed.toHexString(),
            chainId: chainId,
            assetSymbol: chainAsset.asset.symbol
        )
    }
}

extension GiftPrepareShareInteractor: AnyProviderAutoCleaning {}

extension GiftPrepareShareInteractor: GiftsLocalStorageSubscriber, GiftsLocalSubscriptionHandler {
    func handleAllGifts(result: Result<[DataProviderChange<GiftModel>], Error>) {
        switch result {
        case let .success(changes):
            guard
                let gift = changes.mergeToDict([:])[giftId],
                let chain = chainRegistry.getChain(for: gift.chainAssetId.chainId),
                let chainAsset = chain.chainAsset(for: gift.chainAssetId.assetId)
            else { return }

            if chainAsset.asset.isEvmNative, gift.status.isCompleted {
                statusTracker?.stopTracking()
                quoteCall.cancel()
            } else if gift.status == .pending {
                statusTracker?.startTracking(for: gift)
            }

            presenter?.didReceive(GiftPrepareShareInteractorOutputData(chainAsset: chainAsset, gift: gift))
        case let .failure(error):
            presenter?.didReceive(error)
            logger.error("Failed on local gift subscription: \(error)")
        }
    }
}

extension GiftPrepareShareInteractor: GiftPrepareShareInteractorInputProtocol {
    func setup() {
        clear(streamableProvider: &giftsProvider)
        giftsProvider = subscribeAllGifts(for: selectedWallet.metaId)
    }

    func share(
        gift: GiftModel,
        chainAsset: ChainAsset
    ) {
        guard !quoteCall.hasCall else { return }

        guard chainAsset.asset.isAnyEvm else {
            fetchSharingPayload(gift: gift, chainAsset: chainAsset)
            return
        }

        do {
            try coordinator.validateSharing(for: EvmGiftSpendKey(gift))
        } catch {
            presenter?.didFailShare(error)
            return
        }

        let quote = reclaimWrapperFactory.quoteGift(gift, selectedWallet: selectedWallet)
        let local = giftRepository.fetchOperation(by: { gift.identifier }, options: .init())
        let check = ClosureOperation<Void> {
            guard
                try quote.targetOperation.extractNoCancellableResultData().canShare,
                let current = try local.extractNoCancellableResultData(),
                current.status == .pending
            else { throw GiftSpendError.insufficientBalance }
        }

        check.addDependency(local)
        check.addDependency(quote.targetOperation)

        executeCancellable(
            wrapper: quote.insertingHead(operations: [local]).insertingTail(operation: check),
            inOperationQueue: operationQueue,
            backingCallIn: quoteCall,
            runningCallbackIn: .main
        ) { [weak self] result in
            switch result {
            case .success:
                self?.fetchSharingPayload(gift: gift, chainAsset: chainAsset)
            case let .failure(error):
                self?.presenter?.didFailShare(error)
            }
        }
    }

    func reclaim(gift: GiftModel, confirmedAmount: BigUInt?) {
        guard !quoteCall.hasCall else { return }

        let submission = confirmedAmount.map {
            reclaimWrapperFactory.reclaimGift(gift, selectedWallet: selectedWallet, confirmedAmount: $0)
        }

        let wrapper: CompoundOperationWrapper<Void>?
        guard
            let chain = chainRegistry.getChain(for: gift.chainAssetId.chainId),
            let asset = chain.asset(for: gift.chainAssetId.assetId)
        else {
            presenter?.didReceive(ChainRegistryError.connectionUnavailable)
            return
        }

        if asset.isAnyEvm {
            guard let recipient = selectedWallet.fetch(for: chain.accountRequest())?.accountId else {
                presenter?.didReceive(GiftReclaimWalletCheckError.noAccountForChain(
                    chainId: chain.chainId,
                    name: chain.name
                ))
                return
            }

            let key = EvmGiftSpendKey(gift)
            wrapper = coordinator.perform(
                .reclaim(recipient),
                for: key,
                revision: coordinator.revision(for: key),
                budget: EvmTransactionMonitorTiming(chain: chain).waitBudget,
                submission: submission
            )
        } else {
            wrapper = submission
        }

        guard let wrapper else {
            provideReclaimAmount(gift: gift)
            return
        }

        execute(
            wrapper: wrapper,
            inOperationQueue: operationQueue,
            runningCallbackIn: .main
        ) { [weak self] result in
            switch result {
            case .success:
                self?.presenter?.didReceiveClaimSuccess()
            case let .failure(GiftSpendError.amountChanged(amount)):
                self?.presenter?.didReceiveReclaimAmount(amount)
            case let .failure(error):
                self?.presenter?.didReceive(error)
            }
        }
    }
}

private extension GiftPrepareShareInteractor {
    func provideReclaimAmount(gift: GiftModel) {
        executeCancellable(
            wrapper: reclaimWrapperFactory.quoteGift(gift, selectedWallet: selectedWallet),
            inOperationQueue: operationQueue,
            backingCallIn: quoteCall,
            runningCallbackIn: .main
        ) { [weak self] result in
            switch result {
            case let .success(quote):
                self?.presenter?.didReceiveReclaimAmount(quote.reclaimAmount)
            case let .failure(error):
                self?.presenter?.didReceive(error)
            }
        }
    }
}

struct GiftPrepareShareInteractorOutputData {
    let chainAsset: ChainAsset
    let gift: GiftModel
}

struct GiftSharingPayload {
    let seed: String
    let chainId: ChainModel.Id
    let assetSymbol: AssetModel.Symbol
}
