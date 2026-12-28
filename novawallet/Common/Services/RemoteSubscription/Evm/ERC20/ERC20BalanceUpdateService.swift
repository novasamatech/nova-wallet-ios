import Foundation
import Operation_iOS
import web3swift
import Web3Core
import SubstrateSdk
import BigInt

typealias ERC20UpdateServiceCompletionClosure = () -> Void

final class ERC20BalanceUpdateService: BaseSyncService, AnyCancellableCleaning {
    let holder: AccountAddress
    let assetContracts: Set<EvmAssetContractId>
    private let read: EvmBalanceRead
    let updateHandler: EvmBalanceUpdateHandling
    let operationQueue: OperationQueue
    let block: EvmBalanceUpdateBlock
    let queryMessageFactory: EvmQueryContractMessageFactoryProtocol
    let completion: ERC20UpdateServiceCompletionClosure?
    let workQueue: DispatchQueue

    let callStore = CancellableCallStore()

    init(
        holder: AccountAddress,
        assetContracts: Set<EvmAssetContractId>,
        read: EvmBalanceRead,
        updateHandler: EvmBalanceUpdateHandling,
        operationQueue: OperationQueue,
        block: EvmBalanceUpdateBlock,
        queryMessageFactory: EvmQueryContractMessageFactoryProtocol,
        workQueue: DispatchQueue,
        logger: LoggerProtocol,
        completion: ERC20UpdateServiceCompletionClosure?
    ) {
        self.holder = holder
        self.assetContracts = assetContracts
        self.read = read
        self.updateHandler = updateHandler
        self.operationQueue = operationQueue
        self.workQueue = workQueue
        self.block = block
        self.queryMessageFactory = queryMessageFactory
        self.completion = completion

        super.init(logger: logger)
    }

    private func handleAndComplete(balances: [ChainAssetId: BigUInt], holder: AccountAddress) {
        callStore.cancel()

        let wrapper = updateHandler.onBalanceUpdateWrapper(
            balances: balances,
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
            switch result {
            case .success:
                self?.completeImmediate(nil)
                self?.workQueue.async { [weak self] in
                    guard let self, getIsActive() else { return }
                    completion?()
                }
            case let .failure(error):
                self?.completeImmediate(error)
            }
        }
    }

    private func extractBalances(
        from responses: [Result<JSON, Error>],
        assetContracts: [EvmAssetContractId]
    ) -> [ChainAssetId: BigUInt] {
        zip(assetContracts, responses).reduce(
            into: [ChainAssetId: BigUInt]()
        ) { accum, contractAndResponse in
            let assetContract = contractAndResponse.0

            switch contractAndResponse.1 {
            case let .success(json):
                if
                    let amountString = json.stringValue,
                    let amount = BigUInt.fromHexString(amountString) {
                    accum[assetContract.chainAssetId] = amount
                } else {
                    logger.error("Unexpected format: \(json)")
                }
            case let .failure(error):
                logger.error("Unexpected error: \(error)")
            }
        }
    }

    private func submitBatch(
        for contracts: [EvmAssetContractId],
        connection: JSONRPCEngine,
        receive: @escaping (Result<[Result<JSON, Error>], Error>) -> Void
    ) throws -> [UInt16] {
        let batchId = UUID().uuidString

        do {
            for assetContract in contracts {
                let call = try queryMessageFactory.erc20Balance(
                    of: holder,
                    contractAddress: assetContract.contract
                )

                let params = EvmQueryMessage.Params(call: call, block: block.fetchRequestedAt)
                try connection.addBatchCallMethod(EvmQueryMessage.method, params: params, batchId: batchId)
            }

            return try connection.submitBatch(
                for: batchId,
                options: JSONRPCOptions(resendOnReconnect: true)
            ) { responses in
                receive(.success(responses))
            }
        } catch {
            connection.clearBatch(for: batchId)
            throw error
        }
    }

    override func performSyncUp() {
        guard isActive else { return }

        let contracts = Array(assetContracts)
        let request: EvmBalanceRead.Request<[Result<JSON, Error>]> = { [weak self] connection, receive in
            guard let self else { throw JSONRPCEngineError.clientCancelled }
            return try submitBatch(for: contracts, connection: connection, receive: receive)
        }

        read.start(on: workQueue, locking: mutex, request: request) { [weak self] result in
            guard let self, isActive, isSyncing else { return }

            switch result {
            case let .success(responses):
                let balances = extractBalances(from: responses, assetContracts: contracts)
                handleAndComplete(balances: balances, holder: holder)
            case let .failure(error):
                completeImmediate(error)
            }
        }
    }

    override func stopSyncUp() {
        read.cancel()
        callStore.cancel()
    }
}
