import Foundation
import SubstrateSdk
import Operation_iOS

final class PooledBalanceUpdatingService: BaseSyncService, RuntimeConstantFetching {
    struct RemoteSource {
        let connection: JSONRPCEngine
        let runtimeService: RuntimeCodingServiceProtocol
    }

    // What the subscriptions of the service depend on in a runtime: a change of any of it restarts them, and
    // they are made from these values alone
    struct RuntimeFeatures: Equatable {
        let hasPools: Bool
        let hasDelegatedStaking: Bool

        init(codingFactory: RuntimeCoderFactoryProtocol) {
            hasPools = NominationPools.isSupported(by: codingFactory)
            hasDelegatedStaking = codingFactory.hasStorage(for: DelegatedStakingPallet.delegatorsPath)
        }
    }

    let accountId: AccountId
    let chainAsset: ChainAsset
    let runtimeConnectionStore: RuntimeConnectionStoring
    let repository: AnyDataProviderRepository<PooledAssetBalance>
    let eventCenter: EventCenterProtocol
    let workingQueue: DispatchQueue
    let operationQueue: OperationQueue

    private let poolsSupportCallStore = CancellableCallStore()

    // nil until the runtime is known
    private var runtimeFeatures: RuntimeFeatures?

    private var poolMemberSubscription: CallbackStorageSubscription<NominationPools.PoolMember>?

    private var stateSubscription: CallbackBatchStorageSubscription<PooledBalanceStateChange>?

    // Each number grows when its subscription is replaced or dropped. A callback that was already on its
    // way at that moment carries the previous number and is ignored: it belongs to a sync that is over.
    private var poolMemberGeneration = 0
    private var stateGeneration = 0

    private var state: PooledBalanceState?

    init(
        accountId: AccountId,
        chainAsset: ChainAsset,
        repository: AnyDataProviderRepository<PooledAssetBalance>,
        runtimeConnectionStore: RuntimeConnectionStoring,
        eventCenter: EventCenterProtocol,
        operationQueue: OperationQueue,
        workingQueue: DispatchQueue,
        logger: LoggerProtocol
    ) {
        self.accountId = accountId
        self.chainAsset = chainAsset
        self.repository = repository
        self.runtimeConnectionStore = runtimeConnectionStore
        self.eventCenter = eventCenter
        self.workingQueue = workingQueue
        self.operationQueue = operationQueue

        super.init(logger: logger)
    }

    override func performSyncUp() {
        clearSubscriptions()

        // a repeated attempt starts from scratch, otherwise the pool state subscription is never restored
        state = nil
        runtimeFeatures = nil

        // observers are deduplicated, a repeated attempt does not add a second one
        eventCenter.add(observer: self, dispatchIn: workingQueue)

        resolvePoolsSupport()
    }

    override func stopSyncUp() {
        eventCenter.remove(observer: self)
        poolsSupportCallStore.cancel()
        state = nil
        runtimeFeatures = nil
        clearSubscriptions()

        logger.debug("Stop pool external sync for: \(chainAsset.chain.name) \(accountId.toHexString())")
    }

    // throttle() skips stopSyncUp() once a sync completed, while the subscriptions stay alive after that
    override func deactivate() {
        stopSyncUp()
    }

    private func clearSubscriptions() {
        clearPoolMemberSubscription()
        clearStateSubscription()
    }

    private func clearPoolMemberSubscription() {
        poolMemberSubscription = nil
        poolMemberGeneration += 1
    }

    private func clearStateSubscription() {
        stateSubscription?.unsubscribe()
        stateSubscription = nil
        stateGeneration += 1
    }

    private func resolvePoolsSupport() {
        poolsSupportCallStore.cancel()

        do {
            let remoteSource = try RemoteSource(
                connection: runtimeConnectionStore.getConnection(),
                runtimeService: runtimeConnectionStore.getRuntimeProvider()
            )

            let wrapper = CompoundOperationWrapper(
                targetOperation: remoteSource.runtimeService.fetchCoderFactoryOperation()
            )

            executeCancellable(
                wrapper: wrapper,
                inOperationQueue: operationQueue,
                backingCallIn: poolsSupportCallStore,
                runningCallbackIn: workingQueue,
                mutex: mutex
            ) { [weak self] result in
                switch result {
                case let .success(codingFactory):
                    self?.apply(
                        runtimeFeatures: RuntimeFeatures(codingFactory: codingFactory),
                        remoteSource: remoteSource
                    )
                case let .failure(error):
                    self?.completeImmediate(error)
                }
            }
        } catch {
            logger.error("No connection or runtime for pool external sync: \(chainAsset.chain.name)")
            completeImmediate(error)
        }
    }

    private func apply(runtimeFeatures newFeatures: RuntimeFeatures, remoteSource: RemoteSource) {
        // a runtime upgrade that changed nothing the subscriptions depend on must not restart them
        guard isActive, runtimeFeatures != newFeatures else {
            return
        }

        runtimeFeatures = newFeatures

        // What is subscribed depends on the runtime: with delegated staking the part of the stake held on
        // the member's own account is subscribed too, otherwise it would be counted twice
        clearSubscriptions()
        state = nil

        if newFeatures.hasPools {
            subscribePoolResolution(for: accountId, remoteSource: remoteSource)
        } else {
            logger.debug("No nomination pools in runtime: \(chainAsset.chain.name)")

            // a stake kept from a runtime that had the pallet must leave the balance
            saveState(nil)
        }
    }

    private func subscribePoolResolution(for accountId: AccountId, remoteSource: RemoteSource) {
        let request = MapSubscriptionRequest(storagePath: NominationPools.poolMembersPath, localKey: .empty) {
            BytesCodable(wrappedValue: accountId)
        }

        clearPoolMemberSubscription()

        let generation = poolMemberGeneration

        poolMemberSubscription = CallbackStorageSubscription(
            request: request,
            connection: remoteSource.connection,
            runtimeService: remoteSource.runtimeService,
            repository: nil,
            operationQueue: operationQueue,
            callbackQueue: workingQueue
        ) { [weak self] result in
            self?.mutex.lock()

            if self?.isActive == true, self?.poolMemberGeneration == generation {
                self?.handlePoolMember(result: result, accountId: accountId, remoteSource: remoteSource)
            }

            self?.mutex.unlock()
        }
    }

    /// Must be called under the mutex, for a change of the current pool member subscription only
    func handlePoolMember(
        result: Result<NominationPools.PoolMember?, Error>,
        accountId: AccountId,
        remoteSource: RemoteSource
    ) {
        switch result {
        case let .success(optPoolMember):
            markSyncingImmediate()

            if let poolMember = optPoolMember {
                if let state = state, poolMember.poolId == state.poolId {
                    let newState = state.applying(newPoolMember: poolMember)
                    self.state = newState
                    saveState(newState)
                    return
                }

                state = .init(
                    poolMember: poolMember,
                    ledger: nil,
                    bondedPool: nil,
                    subPools: nil,
                    stakingDelegation: nil
                )

                resolvePalletIdAndSubscribeState(
                    for: poolMember,
                    accountId: accountId,
                    remoteSource: remoteSource
                )
            } else {
                state = nil

                // the pool the member left has nothing to tell anymore
                clearStateSubscription()

                saveState(nil)
            }
        case let .failure(error):
            completeImmediate(error)
        }
    }

    private func resolvePalletIdAndSubscribeState(
        for poolMember: NominationPools.PoolMember,
        accountId: AccountId,
        remoteSource: RemoteSource
    ) {
        let generation = poolMemberGeneration

        let wrapper = createPalletIdWrapper(for: remoteSource.runtimeService)

        execute(
            wrapper: wrapper,
            inOperationQueue: operationQueue,
            runningCallbackIn: workingQueue
        ) { [weak self] result in
            self?.mutex.lock()

            defer {
                self?.mutex.unlock()
            }

            guard self?.isActive == true, self?.poolMemberGeneration == generation else {
                self?.logger.warning("Tried to query pallet id but subscription changed")
                return
            }

            // the features of the runtime are the ones that restart the subscriptions when they change
            guard let runtimeFeatures = self?.runtimeFeatures else {
                self?.logger.error("Pool member is known before the runtime features of its network")
                self?.completeImmediate(CommonError.dataCorruption)
                return
            }

            switch result {
            case let .success(palletId):
                if
                    let poolAccountId = try? NominationPools.derivedAccount(
                        for: poolMember.poolId,
                        accountType: .bonded,
                        palletId: palletId
                    ) {
                    self?.logger.debug("Derived pool account id: \(poolAccountId.toHex())")

                    self?.subscribeState(
                        for: poolAccountId,
                        poolId: poolMember.poolId,
                        delegatorAccountId: accountId,
                        supportsDelegatedStaking: runtimeFeatures.hasDelegatedStaking,
                        remoteSource: remoteSource
                    )
                } else {
                    self?.logger.error("Can't derive pool account id")
                    self?.completeImmediate(CommonError.dataCorruption)
                }
            case let .failure(error):
                self?.logger.error("Can't get pallet id \(error)")
                self?.completeImmediate(error)
            }
        }
    }

    private func subscribeState(
        for poolAccountId: AccountId,
        poolId: NominationPools.PoolId,
        delegatorAccountId: AccountId,
        supportsDelegatedStaking: Bool,
        remoteSource: RemoteSource
    ) {
        clearStateSubscription()

        let generation = stateGeneration

        let requests = prepareStateRequests(
            for: poolAccountId,
            poolId: poolId,
            delegatorAccountId: delegatorAccountId,
            supportsDelegatedStaking: supportsDelegatedStaking
        )

        stateSubscription = CallbackBatchStorageSubscription(
            requests: requests,
            connection: remoteSource.connection,
            runtimeService: remoteSource.runtimeService,
            repository: nil,
            operationQueue: operationQueue,
            callbackQueue: workingQueue
        ) { [weak self] result in
            self?.mutex.lock()

            if self?.isActive == true, self?.stateGeneration == generation {
                self?.handleStateSubscription(result: result)
            }

            self?.mutex.unlock()
        }

        stateSubscription?.subscribe()
    }

    private func handleStateSubscription(result: Result<PooledBalanceStateChange, Error>) {
        switch result {
        case let .success(stateChange):
            guard let state = state else {
                completeImmediate(CommonError.dataCorruption)
                logger.error("Expected state but not found")
                return
            }

            let newState = state.applying(change: stateChange)
            self.state = newState

            logger.debug("Pool new state: \(newState)")

            saveState(newState)
        case let .failure(error):
            completeImmediate(error)
        }
    }
}

extension PooledBalanceUpdatingService: EventVisitorProtocol {
    func processRuntimeCoderReady(event: RuntimeCoderCreated) {
        guard event.chainId == chainAsset.chain.chainId else {
            return
        }

        mutex.lock()

        defer {
            mutex.unlock()
        }

        guard isActive else {
            return
        }

        // a runtime upgrade may add or remove the pallet
        resolvePoolsSupport()
    }
}
