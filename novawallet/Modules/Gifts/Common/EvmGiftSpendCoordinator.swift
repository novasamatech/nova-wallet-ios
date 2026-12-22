import Foundation
import Operation_iOS

struct EvmGiftSpendKey: Hashable {
    let chainId: ChainModel.Id
    let accountId: AccountId

    init(chainId: ChainModel.Id, accountId: AccountId) {
        self.chainId = chainId
        self.accountId = accountId
    }

    init(_ gift: GiftModel) {
        self.init(chainId: gift.chainAssetId.chainId, accountId: gift.giftAccountId)
    }
}

enum EvmGiftSpendError: Error {
    case pending
    case refreshRequired
}

enum EvmGiftSpend: Equatable {
    case claim(AccountId, nativeAssetId: AssetModel.Id? = nil)
    case reclaim(AccountId)

    func status(for assetId: AssetModel.Id) -> GiftModel.Status? {
        switch self {
        case let .claim(_, nativeAssetId):
            nativeAssetId == assetId ? .claimed : nil
        case .reclaim:
            .reclaimed
        }
    }
}

final class EvmGiftSpendCoordinator {
    static let shared = EvmGiftSpendCoordinator(
        tracking: TransactionTrackingFacade.shared,
        operationQueue: OperationManagerFacade.sharedDefaultQueue,
        repository: AccountRepositoryFactory(storageFacade: UserDataStorageFacade.shared)
            .createGiftsRepository(for: nil),
        payoutFactory: EvmGiftPayoutOperationFactory(
            chainRegistry: ChainRegistryFacade.sharedRegistry,
            repositoryFactory: SubstrateRepositoryFactory(),
            operationQueue: OperationManagerFacade.sharedDefaultQueue
        )
    )

    typealias Completion = (Result<Void, Error>) -> Void

    fileprivate final class Attempt {
        let spend: EvmGiftSpend
        var transaction: EvmSubmittedTransaction?
        var recovered: EvmGiftSpend?
        var waiters: [Completion] = []
        var observing = false

        init(spend: EvmGiftSpend) {
            self.spend = spend
        }
    }

    private let tracking: TransactionTrackingFacadeProtocol
    private let operationQueue: OperationQueue
    private let repository: AnyDataProviderRepository<GiftModel>
    private let payoutFactory: EvmGiftPayoutOperationFactory?
    private let mutex = NSLock()
    private var attempts: [EvmGiftSpendKey: Attempt] = [:]
    private var confirmed: [EvmGiftSpendKey: EvmGiftSpend] = [:]
    private var revisions: [EvmGiftSpendKey: UUID] = [:]

    init(
        tracking: TransactionTrackingFacadeProtocol,
        operationQueue: OperationQueue,
        repository: AnyDataProviderRepository<GiftModel>,
        payoutFactory: EvmGiftPayoutOperationFactory? = nil
    ) {
        self.tracking = tracking
        self.operationQueue = operationQueue
        self.repository = repository
        self.payoutFactory = payoutFactory
    }

    func revision(for key: EvmGiftSpendKey) -> UUID? {
        mutex.lock()
        defer { mutex.unlock() }

        return revisions[key]
    }

    func validateSharing(for key: EvmGiftSpendKey) throws {
        mutex.lock()
        defer { mutex.unlock() }

        guard attempts[key] == nil else { throw EvmGiftSpendError.pending }
        guard confirmed[key] == nil else { throw GiftClaimError.alreadyClaimed }
    }

    func confirmedSpend(for key: EvmGiftSpendKey) -> EvmGiftSpend? {
        mutex.lock()
        defer { mutex.unlock() }

        return confirmed[key]
    }

    func didTrack(_ transaction: EvmSubmittedTransaction, for key: EvmGiftSpendKey) {
        mutex.lock()
        defer { mutex.unlock() }

        attempts[key]?.transaction = transaction
    }

    func perform(
        _ spend: EvmGiftSpend,
        for key: EvmGiftSpendKey,
        revision: UUID?,
        budget: TimeInterval,
        submission: CompoundOperationWrapper<Void>?
    ) -> CompoundOperationWrapper<Void>? {
        mutex.lock()

        if let attempt = attempts[key] {
            mutex.unlock()

            guard attempt.spend == spend else { return .createWithError(EvmGiftSpendError.pending) }

            return join(attempt, for: key, budget: budget)
        }

        switch (confirmed[key], spend) {
        case (.none, _), (.claim(_, nil), .reclaim):
            break
        default:
            mutex.unlock()
            return .createWithError(GiftClaimError.alreadyClaimed)
        }

        guard let submission else {
            mutex.unlock()
            return nil
        }

        guard revisions[key] == revision else {
            mutex.unlock()
            return .createWithError(EvmGiftSpendError.refreshRequired)
        }

        let attempt = Attempt(spend: spend)
        attempts[key] = attempt
        mutex.unlock()

        let operation = AsyncClosureOperation<Void> { completion in
            self.attach(completion, to: attempt, for: key, budget: budget)

            execute(wrapper: submission, inOperationQueue: self.operationQueue, runningCallbackIn: nil) { result in
                self.finish(attempt, for: key, result: result)
            }
        }

        return CompoundOperationWrapper(targetOperation: operation)
    }
}

private extension EvmGiftSpendCoordinator {
    enum Constants {
        static let observationBudget: TimeInterval = 24 * 60 * 60
    }

    func join(_ attempt: Attempt, for key: EvmGiftSpendKey, budget: TimeInterval) -> CompoundOperationWrapper<Void> {
        let operation = AsyncClosureOperation<Void> { completion in
            self.attach(completion, to: attempt, for: key, budget: budget)
        }

        return CompoundOperationWrapper(targetOperation: operation)
    }

    func attach(
        _ completion: @escaping Completion,
        to attempt: Attempt,
        for key: EvmGiftSpendKey,
        budget: TimeInterval
    ) {
        mutex.lock()
        guard attempts[key] === attempt else {
            let succeeded = confirmed[key] == attempt.spend
            mutex.unlock()
            completion(succeeded ? .success(()) : .failure(EvmGiftSpendError.refreshRequired))
            return
        }

        let resume = attempt.waiters.isEmpty && attempt.transaction != nil
        attempt.waiters.append(completion)
        mutex.unlock()

        if resume {
            observe(attempt, for: key, budget: budget)
        }
    }

    func finish(
        _ attempt: Attempt,
        for key: EvmGiftSpendKey,
        result: Result<Void, Error>
    ) {
        mutex.lock()
        guard attempts[key] === attempt else {
            mutex.unlock()
            return
        }

        let waiters = attempt.waiters
        attempt.waiters = []

        var outcome = result
        var settled: EvmGiftSpend?
        var observeLate = false
        if case let .failure(GiftClaimError.giftClaimFailed(_, error as EvmTransactionMonitorError)) = result,
           error.mayStillLand {
            observeLate = !attempt.observing
            attempt.observing = true
        } else {
            attempts[key] = nil
            revisions[key] = UUID()

            if case .success = result {
                settled = attempt.spend
            } else if let recovered = attempt.recovered, attempt.transaction == nil {
                settled = recovered
                outcome = .failure(GiftClaimError.alreadyClaimed)
            }

            if let settled { confirmed[key] = settled }
        }
        mutex.unlock()

        if let settled {
            persist(settled, for: key)
        }

        if observeLate {
            observe(attempt, for: key, budget: Constants.observationBudget, late: true)
        }

        waiters.forEach { $0(outcome) }
    }

    func observe(_ attempt: Attempt, for key: EvmGiftSpendKey, budget: TimeInterval, late: Bool = false) {
        mutex.lock()
        guard attempts[key] === attempt, let transaction = attempt.transaction else {
            mutex.unlock()
            return
        }
        let shouldRestart = !late && !attempt.observing
        mutex.unlock()

        let trackingKey = TransactionTrackingKey(chainId: key.chainId, transactionHash: transaction.transactionHash)
        if shouldRestart {
            tracking.track(TransactionTrackingRequest(
                key: trackingKey,
                evidence: .evm(.init(sender: transaction.sender, nonce: transaction.nonce)),
                mode: .fresh
            ))
        }

        let wrapper = tracking.createResultWrapper(for: trackingKey, budget: budget)
        execute(wrapper: wrapper, inOperationQueue: operationQueue, runningCallbackIn: nil) { result in
            self.handle(result, for: key, attempt: attempt, late: late, hash: transaction.transactionHash)
        }
    }

    func handle(
        _ result: Result<TransactionTrackingResult, Error>,
        for key: EvmGiftSpendKey,
        attempt: Attempt,
        late: Bool,
        hash: String
    ) {
        switch result {
        case .success(.resolved(.included)):
            finish(attempt, for: key, result: .success(()))
        case .success(.resolved):
            finish(attempt, for: key, result: .failure(EvmGiftSpendError.refreshRequired))
        case .failure, .success(.stillPending):
            if late {
                mutex.lock()
                attempt.observing = false
                mutex.unlock()
            } else {
                let error = EvmTransactionMonitorError.stillPending(transactionHash: hash)
                let failure = GiftClaimError.giftClaimFailed(claimingAccountId: key.accountId, underlyingError: error)
                finish(attempt, for: key, result: .failure(failure))
            }
        }
    }

    func persist(_ spend: EvmGiftSpend, for key: EvmGiftSpendKey) {
        if case .claim(_, nil) = spend { return }

        let fetch = repository.fetchOperation(by: key.accountId.toHex(), options: .init())
        let save = repository.saveOperation({
            guard
                let gift = try fetch.extractNoCancellableResultData(),
                EvmGiftSpendKey(gift) == key,
                let status = spend.status(for: gift.chainAssetId.assetId),
                !gift.status.isCompleted
            else { return [] }

            return [gift.updating(status: status)]
        }, { [] })

        save.addDependency(fetch)
        operationQueue.addOperations([fetch, save], waitUntilFinished: false)
    }
}

extension EvmGiftSpendCoordinator {
    func createSpentWrapper(for accountId: AccountId, chainAssetId: ChainAssetId) -> CompoundOperationWrapper<Bool> {
        let key = EvmGiftSpendKey(chainId: chainAssetId.chainId, accountId: accountId)
        if confirmedSpend(for: key)?.status(for: chainAssetId.assetId) != nil {
            return .createWithResult(true)
        }

        let fetch = repository.fetchOperation(by: accountId.toHex(), options: .init())
        let check = OperationCombiningService<Bool>.compoundNonOptionalWrapper(operationQueue: operationQueue) {
            guard let gift = try fetch.extractNoCancellableResultData(),
                  gift.giftAccountId == accountId, gift.chainAssetId == chainAssetId else {
                return .createWithResult(false)
            }

            return self.createSpentWrapper(for: gift)
        }
        check.addDependency(operations: [fetch])

        return check.insertingHead(operations: [fetch])
    }

    func createSpentWrapper(for gift: GiftModel, watching: Bool = false) -> CompoundOperationWrapper<Bool> {
        let key = EvmGiftSpendKey(gift)
        mutex.lock()

        let isSpent = gift.status.isCompleted || confirmed[key]?.status(for: gift.chainAssetId.assetId) != nil
        let deferToTracking = watching && attempts[key] != nil
        let revision = revisions[key]
        mutex.unlock()

        guard !isSpent, !deferToTracking, let payoutFactory else { return .createWithResult(isSpent) }

        let wrapper = payoutFactory.createWrapper(for: gift)
        let resolve = ClosureOperation<Bool> {
            do {
                if let recipient = try wrapper.targetOperation.extractNoCancellableResultData() {
                    let spend = EvmGiftSpend.claim(recipient, nativeAssetId: gift.chainAssetId.assetId)
                    self.recover(spend, for: key, revision: revision, watching: watching)
                    return true
                }
            } catch {
                // Pruned history cannot disqualify an otherwise valid recovery.
                if watching || wrapper.targetOperation.isCancelled { throw error }
            }

            return self.confirmedSpend(for: key)?.status(for: gift.chainAssetId.assetId) != nil
        }
        resolve.addDependency(wrapper.targetOperation)

        return wrapper.insertingTail(operation: resolve)
    }

    private func recover(_ spend: EvmGiftSpend, for key: EvmGiftSpendKey, revision: UUID?, watching: Bool) {
        mutex.lock()
        guard revisions[key] == revision, confirmed[key] == nil else {
            mutex.unlock()
            return
        }

        if let attempt = attempts[key] {
            // A preflight check can find a prior payout while this submission owns the reservation.
            if !watching, attempt.transaction == nil { attempt.recovered = spend }
            mutex.unlock()
            return
        }

        confirmed[key] = spend
        revisions[key] = UUID()
        mutex.unlock()

        persist(spend, for: key)
    }
}
