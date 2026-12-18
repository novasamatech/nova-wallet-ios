import Foundation
import Operation_iOS
import SubstrateSdk

final class EvmTransactionWatcher {
    typealias Completion = (TransactionWatchResult) -> Void

    struct Provider: Equatable {
        let connectionId: ObjectIdentifier
        let mode: ChainModel.ConnectionMode
        let proxyURL: URL?
        let configuredURLs: Set<String>
    }

    struct Query {
        let operationFactory: EthereumOperationFactoryProtocol
        let provider: Provider

        init(
            connection: JSONRPCEngine,
            mode: ChainModel.ConnectionMode,
            proxyURL: URL? = nil,
            configuredURLs: Set<String> = []
        ) {
            operationFactory = EvmWebSocketOperationFactory(
                connection: connection,
                timeout: JSONRPCTimeout.withNodeSwitch
            )
            provider = Provider(
                connectionId: ObjectIdentifier(connection),
                mode: mode,
                proxyURL: proxyURL,
                configuredURLs: configuredURLs
            )
        }
    }

    let makeQuery: () -> Query?
    let timing: EvmTransactionMonitorTiming
    let processingQueue: DispatchQueue
    let operationQueue: OperationQueue
    let logger: LoggerProtocol

    private lazy var pollScheduler = Scheduler(with: self, callbackQueue: processingQueue)
    private lazy var deadlineScheduler = Scheduler(with: self, callbackQueue: processingQueue)
    private let callStore = CancellableCallStore()

    private var transaction: EvmSubmittedTransaction?
    private var state: EvmTransactionMonitorState?
    private var completion: Completion?
    private var isFinished = false
    private var lastCheckStartedAt: Date?

    init(
        makeQuery: @escaping () -> Query?,
        timing: EvmTransactionMonitorTiming,
        processingQueue: DispatchQueue,
        operationQueue: OperationQueue,
        logger: LoggerProtocol
    ) {
        self.makeQuery = makeQuery
        self.timing = timing
        self.processingQueue = processingQueue
        self.operationQueue = operationQueue
        self.logger = logger
    }
}

extension EvmTransactionWatcher {
    func start(
        watching transaction: EvmSubmittedTransaction,
        submittedAt: Date = Date(),
        deadline: TimeInterval?,
        completion: @escaping Completion
    ) {
        guard !isFinished else { return }

        self.transaction = transaction
        self.completion = completion
        state = EvmTransactionMonitorState(
            transactionHash: transaction.transactionHash,
            nonce: transaction.nonce,
            timing: timing,
            startedAt: submittedAt,
            deadline: deadline
        )

        let nonce = transaction.nonce.map { String($0) } ?? "unknown"
        logger.debug("EVM monitor: watching \(transaction.transactionHash) nonce \(nonce)")

        let remainingTime = deadline.map { $0 - Date().timeIntervalSince(submittedAt) } ?? 0

        if remainingTime > 0 {
            deadlineScheduler.notifyAfter(remainingTime)
        }

        pollScheduler.notifyAfter(nextPollInterval())
    }

    func stop() {
        processingQueue.async {
            self.performStop()
        }
    }

    func checkNow() {
        processingQueue.async { [weak self] in
            guard let self, !isFinished else { return }

            startCheck(trigger: .request)
        }
    }

    func didReceiveHead() {
        guard !isFinished, let state, Date().timeIntervalSince(state.startedAt) < timing.waitBudget else { return }

        if let lastCheckStartedAt, Date().timeIntervalSince(lastCheckStartedAt) < timing.minHeadCheckSpacing {
            return
        }

        startCheck(trigger: .head)
    }
}

private extension EvmTransactionWatcher {
    enum Trigger: String {
        case timer
        case head
        case request
    }

    func performStop() {
        guard !isFinished else { return }

        tearDown()
        completion = nil

        logger.debug("EVM monitor: stopped \(transaction?.transactionHash ?? "before start")")
    }

    func nextPollInterval() -> TimeInterval {
        let age = state.map { Date().timeIntervalSince($0.startedAt) } ?? 0
        return timing.interval(forAge: age)
    }

    func startCheck(trigger: Trigger) {
        guard !isFinished, !callStore.hasCall, let transaction else { return }

        lastCheckStartedAt = Date()

        guard let query = makeQuery() else {
            handle(check: .unavailable, trigger: trigger, provider: nil)
            return
        }

        executeCancellable(
            wrapper: createCheckWrapper(for: transaction, queryOperationFactory: query.operationFactory),
            inOperationQueue: operationQueue,
            backingCallIn: callStore,
            runningCallbackIn: processingQueue
        ) { [weak self] result in
            let check = (try? result.get()) ?? .unavailable
            self?.handle(check: check, trigger: trigger, provider: query.provider)
        }
    }

    func createCheckWrapper(
        for transaction: EvmSubmittedTransaction,
        queryOperationFactory: EthereumOperationFactoryProtocol
    ) -> CompoundOperationWrapper<EvmTransactionMonitorState.Check> {
        let nonceOperation = transaction.nonce.map { _ in
            queryOperationFactory.createTransactionsCountOperation(for: transaction.sender, block: .latest)
        }

        let receiptOperation = queryOperationFactory.createTransactionReceiptOperation(
            for: transaction.transactionHash
        )

        if let nonceOperation {
            receiptOperation.addDependency(nonceOperation)
        }

        let mapOperation = ClosureOperation<EvmTransactionMonitorState.Check> {
            guard case let .success(receipt) = receiptOperation.result else {
                return .unavailable
            }

            if let receipt {
                return .receipt(receipt)
            }

            guard let nonceOperation else {
                return .noReceipt(latestNonce: nil)
            }

            guard case let .success(latestNonce) = nonceOperation.result else {
                return .unavailable
            }

            return .noReceipt(latestNonce: latestNonce.wrappedValue)
        }

        mapOperation.addDependency(receiptOperation)

        return CompoundOperationWrapper(
            targetOperation: mapOperation,
            dependencies: [nonceOperation, receiptOperation].compactMap { $0 }
        )
    }

    func handle(check: EvmTransactionMonitorState.Check, trigger: Trigger, provider: Provider?) {
        guard !isFinished, var state else { return }

        let decision = state.decide(on: check, at: Date())
        self.state = state

        logger.debug("EVM monitor: \(trigger.rawValue) check completed")

        apply(decision, from: provider)
    }

    func verifyDropped(from provider: Provider?) {
        guard let transaction else { return }

        // A new provider must check the nonce itself before a null receipt can confirm a drop.
        guard let provider, let query = makeQuery(), query.provider == provider else {
            apply(.wait)
            return
        }

        let receiptOperation = query.operationFactory.createTransactionReceiptOperation(
            for: transaction.transactionHash
        )

        executeCancellable(
            wrapper: CompoundOperationWrapper(targetOperation: receiptOperation),
            inOperationQueue: operationQueue,
            backingCallIn: callStore,
            runningCallbackIn: processingQueue
        ) { [weak self] result in
            guard let self, !isFinished, let state else { return }

            let decision = state.decideVerification(result)

            logger.debug("EVM monitor: drop verification completed")

            if decision == .dropped, makeQuery()?.provider != provider {
                apply(.wait)
            } else {
                apply(decision)
            }
        }
    }

    func apply(_ decision: EvmTransactionMonitorState.Decision, from provider: Provider? = nil) {
        guard let transaction else { return }

        switch decision {
        case .wait:
            pollScheduler.notifyAfter(nextPollInterval())
        case .verifyDropped:
            verifyDropped(from: provider)
        case let .success(receipt):
            finish(with: .decided(.included(Self.inclusion(from: receipt))))
        case let .failure(receipt):
            finish(with: .decided(.includedFailed(Self.inclusion(from: receipt), .evmReverted)))
        case .dropped:
            logger.warning("EVM monitor: \(transaction.transactionHash) dropped")
            finish(with: .decided(.dropped(.nonceConsumed)))
        case .stillPending:
            logger.warning("EVM monitor: \(transaction.transactionHash) still pending")
            finish(with: .undecided)
        }
    }

    static func inclusion(from receipt: EthereumTransactionReceipt) -> TransactionInclusion {
        TransactionInclusion(
            blockHash: receipt.blockHash,
            blockNumber: receipt.blockNumberValue,
            actualFee: receipt.fee,
            transfers: EvmEventParser().transfers(in: receipt)
        )
    }

    func finish(with result: TransactionWatchResult) {
        guard !isFinished else { return }

        tearDown()

        let completion = completion
        self.completion = nil

        logger.debug("EVM monitor: finished \(transaction?.transactionHash ?? "")")

        completion?(result)
    }

    func tearDown() {
        isFinished = true

        pollScheduler.cancel()
        deadlineScheduler.cancel()
        // A late SDK response can hold the RPC lock. Detach and let bounded requests finish.
        callStore.clear()
    }
}

extension EvmTransactionWatcher: SchedulerDelegate {
    func didTrigger(scheduler: SchedulerProtocol) {
        guard !isFinished else { return }

        if scheduler === deadlineScheduler {
            apply(.stillPending)
        } else {
            startCheck(trigger: .timer)
        }
    }
}
