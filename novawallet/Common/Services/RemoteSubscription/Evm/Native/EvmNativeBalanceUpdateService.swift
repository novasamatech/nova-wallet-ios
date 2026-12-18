import Foundation
import Operation_iOS
import web3swift
import Web3Core
import SubstrateSdk
import BigInt

typealias EvmNativeUpdateServiceCompletionClosure = (Bool?) -> Void

protocol EvmNativeHeadUpdateProtocol: ApplicationServiceProtocol {
    func expireUnansweredReadIfNeeded()
}

final class EvmNativeBalanceUpdateService: BaseSyncService, AnyCancellableCleaning {
    let chainAssetId: ChainAssetId
    let holder: AccountAddress
    private let read: EvmBalanceRead
    let updateHandler: EvmBalanceUpdateHandling
    let operationQueue: OperationQueue
    let workQueue: DispatchQueue
    let block: EvmBalanceUpdateBlock
    let completion: EvmNativeUpdateServiceCompletionClosure?

    private let callStore = CancellableCallStore()

    init(
        holder: AccountAddress,
        chainAssetId: ChainAssetId,
        read: EvmBalanceRead,
        updateHandler: EvmBalanceUpdateHandling,
        operationQueue: OperationQueue,
        workQueue: DispatchQueue,
        block: EvmBalanceUpdateBlock,
        logger: LoggerProtocol,
        completion: EvmNativeUpdateServiceCompletionClosure?
    ) {
        self.holder = holder
        self.chainAssetId = chainAssetId
        self.read = read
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

    private func finishUpdate(hasChanges: Bool?) {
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
            finishUpdate(hasChanges: nil)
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
                finishUpdate(hasChanges: hasChanges)
            case let .failure(error):
                didFail(error)
            }
        }
    }

    override func performSyncUp() {
        guard isActive else { return }

        let params = EvmBalanceMessage.Params(holder: holder, block: block.fetchRequestedAt)
        let request: EvmBalanceRead.Request<String> = { connection, receive in
            let identifier = try connection.callMethod(
                EvmBalanceMessage.method,
                params: params,
                options: .init(resendOnReconnect: true),
                completion: receive
            )
            return [identifier]
        }

        read.start(on: workQueue, locking: mutex, request: request) { [weak self] result in
            guard let self, isActive, isSyncing else { return }

            do {
                let value = try result.get()
                guard let balance = BigUInt.fromHexString(value) else {
                    throw WalletRemoteQueryWrapperFactoryError.unexpectedBalanceValue
                }

                handleAndComplete(balance: balance, holder: holder)
            } catch {
                didFail(error)
            }
        }
    }

    override func stopSyncUp() {
        read.cancel()
        callStore.cancel()
    }
}

extension EvmNativeBalanceUpdateService: EvmNativeHeadUpdateProtocol {
    func expireUnansweredReadIfNeeded() {
        mutex.withLock {
            guard isActive, isSyncing, isCoalescedHeadUpdate, read.cancelOverdueSocketRead() else { return }

            didFail(JSONRPCOperationError.timeout)
        }
    }
}
