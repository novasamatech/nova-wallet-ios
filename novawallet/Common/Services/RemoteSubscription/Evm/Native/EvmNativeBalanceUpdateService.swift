import Foundation
import Operation_iOS
import web3swift
import Web3Core
import SubstrateSdk
import BigInt

typealias EvmNativeUpdateServiceCompletionClosure = (Bool?) -> Void

final class EvmNativeBalanceUpdateService: BaseSyncService, AnyCancellableCleaning {
    let chainAssetId: ChainAssetId
    let holder: AccountAddress
    let connection: JSONRPCEngine
    let updateHandler: EvmBalanceUpdateHandling
    let operationQueue: OperationQueue
    let workQueue: DispatchQueue
    let block: EvmBalanceUpdateBlock
    let completion: EvmNativeUpdateServiceCompletionClosure?

    private final class HeadCompletionGuard {
        private var onDrop: (() -> Void)?

        init(onDrop: @escaping () -> Void) {
            self.onDrop = onDrop
        }

        func disarm() {
            onDrop = nil
        }

        deinit {
            onDrop?()
        }
    }

    private weak var pendingHead: HeadCompletionGuard?
    private var queryId: UInt16?
    private let callStore = CancellableCallStore()

    init(
        holder: AccountAddress,
        chainAssetId: ChainAssetId,
        connection: JSONRPCEngine,
        updateHandler: EvmBalanceUpdateHandling,
        operationQueue: OperationQueue,
        workQueue: DispatchQueue,
        block: EvmBalanceUpdateBlock,
        logger: LoggerProtocol,
        completion: EvmNativeUpdateServiceCompletionClosure?
    ) {
        self.holder = holder
        self.chainAssetId = chainAssetId
        self.connection = connection
        self.updateHandler = updateHandler
        self.operationQueue = operationQueue
        self.workQueue = workQueue
        self.block = block
        self.completion = completion

        super.init(logger: logger)
    }

    private var isCoalescedHeadUpdate: Bool {
        chainAssetId.chainId == KnowChainId.ethereum && block.updateDetectedAt != nil
    }

    private func completeHeadUpdate(hasChanges: Bool?) {
        completeImmediate(nil)

        workQueue.async { [weak self] in
            guard let self, getIsActive() else {
                return
            }

            completion?(hasChanges)
        }
    }

    private func didFail(_ error: Error) {
        if isCoalescedHeadUpdate {
            logger.error("Native balance update failed: \(error)")
            completeHeadUpdate(hasChanges: nil)
        } else {
            completeImmediate(error)
        }
    }

    private func handleAndComplete(balance: Balance, holder: AccountAddress) {
        callStore.cancel()

        let wrapper = updateHandler.onBalanceUpdateWrapper(
            balances: [chainAssetId: balance],
            holder: holder,
            block: block.updateDetectedAt
        )

        executeCancellable(
            wrapper: wrapper,
            inOperationQueue: operationQueue,
            backingCallIn: callStore,
            runningCallbackIn: workQueue,
            mutex: mutex
        ) { [weak self] result in
            guard let self else {
                return
            }

            switch result {
            case let .success(hasChanges):
                if isCoalescedHeadUpdate {
                    completeHeadUpdate(hasChanges: hasChanges)
                } else {
                    completeImmediate(nil)
                    completion?(hasChanges)
                }
            case let .failure(error):
                didFail(error)
            }
        }
    }

    private func extractBalance(from result: Result<String, Error>) -> BigUInt? {
        switch result {
        case let .success(balance):
            let balanceValue = BigUInt.fromHexString(balance)

            if balanceValue == nil {
                logger.warning("Unexpected nil balance: \(chainAssetId)")
            }

            return balanceValue
        case let .failure(error):
            logger.error("Unexpected error: \(error)")
            return nil
        }
    }

    private func makeHeadGuard() -> HeadCompletionGuard? {
        guard isCoalescedHeadUpdate else {
            return nil
        }

        return HeadCompletionGuard { [weak self, workQueue, mutex] in
            dispatchInQueueWhenPossible(workQueue, locking: mutex) { [weak self] in
                guard let self, isActive, isSyncing, queryId != nil, pendingHead == nil else {
                    return
                }

                queryId = nil
                didFail(JSONRPCEngineError.emptyResult)
            }
        }
    }

    private func fetchBalance(for holder: AccountAddress) {
        do {
            let params = EvmBalanceMessage.Params(holder: holder, block: block.fetchRequestedAt)
            let headGuard = makeHeadGuard()
            pendingHead = headGuard
            queryId = try connection.callMethod(
                EvmBalanceMessage.method,
                params: params,
                options: .init(resendOnReconnect: true)
            ) { [weak self, headGuard] (result: Result<String, Error>) in
                headGuard?.disarm()

                guard let self else {
                    return
                }

                dispatchInQueueWhenPossible(workQueue, locking: mutex) { [weak self] in
                    guard let self else {
                        return
                    }

                    if chainAssetId.chainId == KnowChainId.ethereum {
                        guard isActive, isSyncing, queryId != nil else {
                            return
                        }

                        queryId = nil
                    }

                    guard let balance = extractBalance(from: result) else {
                        if isCoalescedHeadUpdate {
                            completeHeadUpdate(hasChanges: nil)
                        }
                        return
                    }

                    handleAndComplete(balance: balance, holder: holder)
                }
            }
        } catch {
            didFail(error)
        }
    }

    override func performSyncUp() {
        fetchBalance(for: holder)
    }

    override func stopSyncUp() {
        if let queryId {
            self.queryId = nil
            if !isCoalescedHeadUpdate || pendingHead != nil {
                connection.cancelForIdentifier(queryId)
            }
        }

        callStore.cancel()
    }
}
