import Foundation
import Operation_iOS
import SubstrateSdk

protocol GiftsStatusTrackerProtocol: AnyObject {
    var delegate: GiftsStatusTrackerDelegate? { get set }

    func startTracking(for gift: GiftModel)

    func stopTracking(for giftAccountId: AccountId)

    func stopTracking()
}

final class GiftsStatusTracker {
    weak var delegate: GiftsStatusTrackerDelegate?

    let coordinator: EvmGiftSpendCoordinator?
    let chainRegistry: ChainRegistryProtocol
    let walletSubscriptionFactory: WalletRemoteSubscriptionFactoryProtocol
    let blockNumberSubscriptionFactory: BlockNumberCallbackSubscriptionFactoryProtocol
    let workingQueue: DispatchQueue
    let operationQueue: OperationQueue
    let logger: LoggerProtocol

    private lazy var localKeyFactory = LocalStorageKeyFactory()

    private let remoteBalancesSubscriptions = InMemoryCache<AccountId, WalletRemoteSubscriptionProtocol>()
    private let blockNumberSubscriptions = InMemoryCache<AccountId, BlockNumberRemoteSubscriptionProtocol>()
    private let syncingAccountIdsCache = InMemoryCache<AccountId, Bool>()
    private let nilBalanceStartBlocks = InMemoryCache<AccountId, BlockNumber>()
    private let giftChainMapping = InMemoryCache<AccountId, ChainModel.Id>()
    private let existingBalances = InMemoryCache<AccountId, AssetBalance>()

    fileprivate final class PayoutCheck {
        let call = CancellableCallStore()
        var lastBalance: Balance?
        var revision: UUID?
        var retry = false
    }

    private let payoutChecks = InMemoryCache<AccountId, PayoutCheck>()

    private let blocksToWait: BlockNumber = 10

    init(
        coordinator: EvmGiftSpendCoordinator? = nil,
        chainRegistry: ChainRegistryProtocol,
        walletSubscriptionFactory: WalletRemoteSubscriptionFactoryProtocol,
        blockNumberSubscriptionFactory: BlockNumberCallbackSubscriptionFactoryProtocol,
        workingQueue: DispatchQueue,
        operationQueue: OperationQueue,
        logger: LoggerProtocol
    ) {
        self.coordinator = coordinator
        self.chainRegistry = chainRegistry
        self.walletSubscriptionFactory = walletSubscriptionFactory
        self.blockNumberSubscriptionFactory = blockNumberSubscriptionFactory
        self.workingQueue = workingQueue
        self.operationQueue = operationQueue
        self.logger = logger
    }

    deinit {
        stopTracking()
    }
}

// MARK: - Private

private extension GiftsStatusTracker {
    func addRemoteBalanceSubscription(
        for gift: GiftModel,
        chainAsset: ChainAsset
    ) {
        let subscription = walletSubscriptionFactory.createSubscription()
        let check = PayoutCheck()

        if chainAsset.asset.isEvmNative {
            cancelPayoutCheck(for: gift.giftAccountId)
            payoutChecks.store(value: check, for: gift.giftAccountId)
        }

        remoteBalancesSubscriptions.store(
            value: subscription,
            for: gift.giftAccountId
        )

        subscription.subscribeBalance(
            for: gift.giftAccountId,
            chainAsset: chainAsset,
            callbackQueue: workingQueue,
            callbackClosure: { [weak self] result in
                switch result {
                case let .success(update):
                    if chainAsset.asset.isEvmNative {
                        self?.handleNativeBalance(update.balance, for: gift, check: check)
                    } else {
                        self?.handleBalanceUpdate(for: gift, balance: update.balance, chainAsset: chainAsset)
                    }
                case let .failure(error):
                    self?.logger.error("Failed remote balance subscription: \(error)")
                }
            }
        )
    }

    func cancelPayoutCheck(for accountId: AccountId) {
        guard let check = payoutChecks.fetchValue(for: accountId) else { return }

        payoutChecks.removeValue(for: accountId)
        workingQueue.async { check.call.cancel() }
    }

    func handleNativeBalance(_ balance: AssetBalance?, for gift: GiftModel, check: PayoutCheck) {
        let id = gift.giftAccountId
        guard payoutChecks.fetchValue(for: id) === check else { return }

        let key = EvmGiftSpendKey(gift)
        if let status = coordinator?.confirmedSpend(for: key)?.status(for: gift.chainAssetId.assetId) {
            check.call.cancel()
            removeSyncingAccountId(id)
            delegate?.giftsTracker(self, didReceive: status, for: id)
            return
        }

        let revision = coordinator?.revision(for: key)
        let attemptEnded = revision != check.revision
        guard let value = balance?.transferable, value != check.lastBalance || attemptEnded || check.retry else {
            if !check.call.hasCall { removeSyncingAccountId(id) }
            return
        }

        let isRetry = value == check.lastBalance && !attemptEnded
        let needsCheck = attemptEnded || (check.lastBalance.map { value < $0 } ?? true)
        check.revision = revision
        check.lastBalance = value
        check.retry = false
        check.call.cancel()

        if value > 0 { delegate?.giftsTracker(self, didReceive: .pending, for: id) }

        guard let coordinator, gift.status == .pending, needsCheck || isRetry else {
            removeSyncingAccountId(id)
            return
        }

        addSyncingAccountId(id)
        executeCancellable(
            wrapper: coordinator.createSpentWrapper(for: gift, watching: true),
            inOperationQueue: operationQueue,
            backingCallIn: check.call,
            runningCallbackIn: workingQueue
        ) { [weak self] result in
            guard let self, payoutChecks.fetchValue(for: id) === check,
                  check.lastBalance == value, check.revision == revision else { return }

            removeSyncingAccountId(id)
            if case let .failure(error) = result {
                check.retry = !isRetry
                logger.error("Could not verify gift payout: \(error)")
            }
            if let status = coordinator.confirmedSpend(for: key)?.status(for: gift.chainAssetId.assetId) {
                delegate?.giftsTracker(self, didReceive: status, for: id)
            }
        }
    }

    func handleBalanceUpdate(
        for gift: GiftModel,
        balance: AssetBalance?,
        chainAsset: ChainAsset
    ) {
        let giftAccountId = gift.giftAccountId
        let chainId = chainAsset.chain.chainId

        var status: GiftModel.Status?

        if let balance, balance.transferable > (gift.amount / 2) {
            existingBalances.store(value: balance, for: giftAccountId)
            status = .pending
        } else if gift.status == .created {
            return
        } else if balance != nil || existingBalances.fetchValue(for: giftAccountId) != nil {
            // don't wait for previously tracked gifts since we know for sure that they existed
            status = .claimed
        }

        guard let status else {
            startBlockCountingIfNeeded(
                for: giftAccountId,
                chainId: chainId
            )

            return
        }

        cancelBlockCounting(for: giftAccountId)
        removeSyncingAccountId(giftAccountId)

        delegate?.giftsTracker(
            self,
            didReceive: status,
            for: giftAccountId
        )
    }

    // MARK: - Block counting

    func startBlockCountingIfNeeded(
        for giftAccountId: AccountId,
        chainId: ChainModel.Id
    ) {
        guard
            nilBalanceStartBlocks.fetchValue(for: giftAccountId) == nil,
            blockNumberSubscriptions.fetchValue(for: giftAccountId) == nil
        else { return }

        do {
            let subscription = try blockNumberSubscriptionFactory.createSubscription(
                for: chainId
            )

            try subscription.start { [weak self, chainId, giftAccountId] result in
                guard let self else { return }

                switch result {
                case let .success(blockNumber):
                    guard let blockNumber else { return }

                    handle(blockNumber, on: chainId)
                case let .failure(error):
                    logger.error("Failed block number subscription: \(error)")

                    cancelBlockCounting(for: giftAccountId)
                }
            }

            blockNumberSubscriptions.store(
                value: subscription,
                for: giftAccountId
            )
        } catch {
            logger.error("Failed block number subscription: \(error)")
        }
    }

    func handle(
        _ blockNumber: BlockNumber,
        on chainId: ChainModel.Id
    ) {
        giftChainMapping.fetchAllPairs().forEach { giftAccountId, giftChainId in
            guard
                giftChainId == chainId,
                blockNumberSubscriptions.fetchValue(for: giftAccountId) != nil
            else { return }

            self.checkBlockProgress(for: giftAccountId, currentBlock: blockNumber)
        }
    }

    func cancelBlockCounting(for giftAccountId: AccountId) {
        nilBalanceStartBlocks.removeValue(for: giftAccountId)
        blockNumberSubscriptions.removeValue(for: giftAccountId)
    }

    func checkBlockProgress(
        for giftAccountId: AccountId,
        currentBlock: BlockNumber
    ) {
        guard let startBlock = nilBalanceStartBlocks.fetchValue(for: giftAccountId) else {
            nilBalanceStartBlocks.store(
                value: currentBlock,
                for: giftAccountId
            )
            return
        }

        let blocksPassed = currentBlock > startBlock ? currentBlock - startBlock : 0

        guard blocksPassed >= blocksToWait else { return }

        cancelBlockCounting(for: giftAccountId)
        removeSyncingAccountId(giftAccountId)
        existingBalances.removeValue(for: giftAccountId)

        delegate?.giftsTracker(
            self,
            didReceive: .claimed,
            for: giftAccountId
        )
    }

    // MARK: - Syncing Account Ids Management

    func addSyncingAccountId(_ accountId: AccountId) {
        let wasAbsent = syncingAccountIdsCache.fetchValue(for: accountId) == nil
        syncingAccountIdsCache.store(value: true, for: accountId)

        guard wasAbsent else { return }

        notifyDelegateAboutSyncingAccountIds()
    }

    func removeSyncingAccountId(_ accountId: AccountId) {
        let wasPresent = syncingAccountIdsCache.fetchValue(for: accountId) != nil
        syncingAccountIdsCache.removeValue(for: accountId)

        guard wasPresent else { return }

        notifyDelegateAboutSyncingAccountIds()
    }

    func clearSyncingAccountIds() {
        syncingAccountIdsCache.removeAllValues()
        notifyDelegateAboutSyncingAccountIds()
    }

    func notifyDelegateAboutSyncingAccountIds() {
        delegate?.giftsTracker(
            self,
            didUpdateTrackingAccountIds: Set(syncingAccountIdsCache.fetchAllKeys())
        )
    }
}

// MARK: - GiftsStatusTrackerProtocol

extension GiftsStatusTracker: GiftsStatusTrackerProtocol {
    func startTracking(for gift: GiftModel) {
        guard
            let chain = chainRegistry.getChain(for: gift.chainAssetId.chainId),
            let chainAsset = chain.chainAsset(for: gift.chainAssetId.assetId),
            gift.status != .created || chainAsset.asset.isAnyEvm
        else { return }

        let giftAccountId = gift.giftAccountId

        if gift.status != .created {
            addSyncingAccountId(giftAccountId)
        }

        giftChainMapping.store(
            value: chain.chainId,
            for: giftAccountId
        )

        addRemoteBalanceSubscription(
            for: gift,
            chainAsset: chainAsset
        )
    }

    func stopTracking(for giftAccountId: AccountId) {
        cancelPayoutCheck(for: giftAccountId)
        remoteBalancesSubscriptions.fetchValue(for: giftAccountId)?.unsubscribe()
        remoteBalancesSubscriptions.removeValue(for: giftAccountId)
        blockNumberSubscriptions.removeValue(for: giftAccountId)
        nilBalanceStartBlocks.removeValue(for: giftAccountId)
        giftChainMapping.removeValue(for: giftAccountId)
        existingBalances.removeValue(for: giftAccountId)
        removeSyncingAccountId(giftAccountId)
    }

    func stopTracking() {
        payoutChecks.fetchAllKeys().forEach { cancelPayoutCheck(for: $0) }
        remoteBalancesSubscriptions.fetchAllValues().forEach { $0.unsubscribe() }
        remoteBalancesSubscriptions.removeAllValues()
        blockNumberSubscriptions.fetchAllValues().forEach { $0.unsubscribe() }
        blockNumberSubscriptions.removeAllValues()
        nilBalanceStartBlocks.removeAllValues()
        giftChainMapping.removeAllValues()
        existingBalances.removeAllValues()
        clearSyncingAccountIds()
    }
}
