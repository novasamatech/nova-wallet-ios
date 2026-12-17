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
    case claim(AccountId)
    case reclaim(AccountId)
}

final class EvmGiftSpendCoordinator {
    static let shared = EvmGiftSpendCoordinator(
        tracking: TransactionTrackingFacade.shared,
        operationQueue: OperationManagerFacade.sharedDefaultQueue,
        repository: AccountRepositoryFactory(storageFacade: UserDataStorageFacade.shared)
            .createGiftsRepository(for: nil)
    )

    typealias Completion = (Result<Void, Error>) -> Void

    fileprivate final class Attempt {
        let spend: EvmGiftSpend
        var transaction: EvmSubmittedTransaction?
        var waiters: [Completion] = []
        var observing = false

        init(spend: EvmGiftSpend) {
            self.spend = spend
        }
    }

    private let tracking: TransactionTrackingFacadeProtocol
    private let operationQueue: OperationQueue
    private let repository: AnyDataProviderRepository<GiftModel>
    private let mutex = NSLock()
    private var attempts: [EvmGiftSpendKey: Attempt] = [:]
    private var confirmed: [EvmGiftSpendKey: EvmGiftSpend] = [:]
    private var revisions: [EvmGiftSpendKey: UUID] = [:]

    init(
        tracking: TransactionTrackingFacadeProtocol,
        operationQueue: OperationQueue,
        repository: AnyDataProviderRepository<GiftModel>
    ) {
        self.tracking = tracking
        self.operationQueue = operationQueue
        self.repository = repository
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

        guard let submission else {
            mutex.unlock()
            return nil
        }

        if let previous = confirmed[key] {
            switch (previous, spend) {
            case (.claim, .reclaim):
                break
            default:
                mutex.unlock()
                return .createWithError(GiftClaimError.alreadyClaimed)
            }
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
        result: Result<Void, Error>,
        resumed: Bool = false
    ) {
        mutex.lock()
        guard attempts[key] === attempt else {
            mutex.unlock()
            return
        }

        let waiters = attempt.waiters
        attempt.waiters = []

        var observeLate = false
        if case let .failure(GiftClaimError.giftClaimFailed(_, error as EvmTransactionMonitorError)) = result,
           error.mayStillLand {
            observeLate = !attempt.observing
            attempt.observing = true
        } else {
            attempts[key] = nil
            revisions[key] = UUID()

            if case .success = result {
                confirmed[key] = attempt.spend
            }
        }
        mutex.unlock()

        if resumed, case .success = result, case .reclaim = attempt.spend {
            persistReclaim(for: key)
        }

        if observeLate {
            observe(attempt, for: key, budget: Constants.observationBudget, late: true)
        }

        waiters.forEach { $0(result) }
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
            finish(attempt, for: key, result: .success(()), resumed: true)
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

    func persistReclaim(for key: EvmGiftSpendKey) {
        let fetch = repository.fetchOperation(by: key.accountId.toHex(), options: .init())
        let save = repository.saveOperation({
            guard let gift = try fetch.extractNoCancellableResultData(), EvmGiftSpendKey(gift) == key else { return [] }

            return [gift.updating(status: .reclaimed)]
        }, { [] })

        save.addDependency(fetch)
        operationQueue.addOperations([fetch, save], waitUntilFinished: false)
    }
}
