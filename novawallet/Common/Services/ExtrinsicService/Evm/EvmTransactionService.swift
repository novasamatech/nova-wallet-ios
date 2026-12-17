import Foundation
import BigInt
import SubstrateSdk
import Operation_iOS

struct EvmSubmittedTransaction {
    let transactionHash: String
    let sender: AccountId
    let nonce: BigUInt?
}

private struct EvmSignedTransaction {
    let rawData: Data
    let nonce: BigUInt

    func resolveHash(
        from sendResult: Result<String, Error>?,
        trustsNodeAnswers: Bool,
        logger: LoggerProtocol
    ) throws -> String {
        switch sendResult {
        case let .success(transactionHash) where trustsNodeAnswers:
            return transactionHash
        case let .success(transactionHash):
            return localHash(replacing: transactionHash, logger: logger)
        case let .failure(error as TransactionSubmissionGuard.Rejected):
            throw error
        case let .failure(error as JSONRPCError)
            where error.isDefinitiveEvmSendRejection(trustsNodePolicy: trustsNodeAnswers):
            throw error
        case let .failure(error):
            logger.warning("Evm send outcome is uncertain, watching local hash: \(error)")
        case .none:
            logger.warning("Evm send has no result, watching local hash")
        }

        return try rawData.keccak256().toHex(includePrefix: true)
    }

    func localHash(replacing nodeHash: String, logger: LoggerProtocol) -> String {
        guard let localHash = try? rawData.keccak256().toHex(includePrefix: true) else {
            return nodeHash
        }

        if localHash.lowercased() != nodeHash.lowercased() {
            logger.warning("Evm send answered a hash other than the local one, watching local hash")
        }

        return localHash
    }
}

typealias EvmFeeTransactionResult = Result<EvmFeeModel, Error>
typealias EvmEstimateFeeClosure = (EvmFeeTransactionResult) -> Void
typealias EvmSubmitTransactionResult = Result<String, Error>
typealias EvmSignTransactionResult = Result<Data, Error>
typealias EvmTransactionSubmitClosure = (EvmSubmitTransactionResult) -> Void
typealias EvmTransactionSignClosure = (EvmSignTransactionResult) -> Void
typealias EvmTransactionBuilderClosure = (EvmTransactionBuilderProtocol) throws -> EvmTransactionBuilderProtocol

protocol EvmTransactionServiceProtocol {
    func estimateFee(
        _ closure: @escaping EvmTransactionBuilderClosure,
        runningIn queue: DispatchQueue,
        completion completionClosure: @escaping EvmEstimateFeeClosure
    )

    func submit(
        _ closure: @escaping EvmTransactionBuilderClosure,
        price: EvmTransactionPrice,
        signer: SigningWrapperProtocol,
        runningIn queue: DispatchQueue,
        completion completionClosure: @escaping EvmTransactionSubmitClosure
    )

    func createSubmissionWrapper(
        _ closure: @escaping EvmTransactionBuilderClosure,
        price: EvmTransactionPrice,
        signer: SigningWrapperProtocol,
        submissionGuard: TransactionSubmissionGuard?
    ) -> CompoundOperationWrapper<EvmSubmittedTransaction>

    func sign(
        _ closure: @escaping EvmTransactionBuilderClosure,
        price: EvmTransactionPrice,
        signer: SigningWrapperProtocol,
        runningIn queue: DispatchQueue,
        completion completionClosure: @escaping EvmTransactionSignClosure
    )
}

final class EvmTransactionService {
    let accountId: AccountId
    let operationFactory: EthereumOperationFactoryProtocol
    let maxPriorityGasPriceProvider: EvmEip1559PriceProviderProtocol?
    let defaultGasPriceProvider: EvmGasPriceProviderProtocol
    let gasLimitProvider: EvmGasLimitProviderProtocol
    let nonceProvider: EvmNonceProviderProtocol
    let chainFormat: ChainFormat
    let evmChainId: String
    let operationQueue: OperationQueue
    let trustsNodeAnswers: Bool
    let logger: LoggerProtocol

    init(
        accountId: AccountId,
        operationFactory: EthereumOperationFactoryProtocol,
        maxPriorityGasPriceProvider: EvmEip1559PriceProviderProtocol?,
        defaultGasPriceProvider: EvmGasPriceProviderProtocol,
        gasLimitProvider: EvmGasLimitProviderProtocol,
        nonceProvider: EvmNonceProviderProtocol,
        chain: ChainModel,
        operationQueue: OperationQueue,
        trustsNodeAnswers: Bool = true,
        logger: LoggerProtocol = Logger.shared
    ) {
        self.accountId = accountId
        self.operationFactory = operationFactory
        self.maxPriorityGasPriceProvider = chain.forcesLegacyEvmTransactions ? nil : maxPriorityGasPriceProvider
        self.defaultGasPriceProvider = defaultGasPriceProvider
        self.gasLimitProvider = gasLimitProvider
        self.nonceProvider = nonceProvider
        chainFormat = chain.chainFormat
        evmChainId = chain.evmChainId
        self.operationQueue = operationQueue
        self.trustsNodeAnswers = trustsNodeAnswers
        self.logger = logger
    }

    init(
        accountId: AccountId,
        operationFactory: EthereumOperationFactoryProtocol,
        maxPriorityGasPriceProvider: EvmEip1559PriceProviderProtocol?,
        defaultGasPriceProvider: EvmGasPriceProviderProtocol,
        gasLimitProvider: EvmGasLimitProviderProtocol,
        nonceProvider: EvmNonceProviderProtocol,
        chainFormat: ChainFormat,
        evmChainId: String,
        operationQueue: OperationQueue,
        trustsNodeAnswers: Bool = true,
        logger: LoggerProtocol = Logger.shared
    ) {
        self.accountId = accountId
        self.operationFactory = operationFactory
        self.maxPriorityGasPriceProvider = maxPriorityGasPriceProvider
        self.defaultGasPriceProvider = defaultGasPriceProvider
        self.gasLimitProvider = gasLimitProvider
        self.nonceProvider = nonceProvider
        self.chainFormat = chainFormat
        self.evmChainId = evmChainId
        self.operationQueue = operationQueue
        self.trustsNodeAnswers = trustsNodeAnswers
        self.logger = logger
    }
}

// MARK: - Private

private extension EvmTransactionService {
    func createSignedTransactionWrapper(
        _ closure: @escaping EvmTransactionBuilderClosure,
        price: EvmTransactionPrice,
        signer: SigningWrapperProtocol
    ) throws -> CompoundOperationWrapper<EvmSignedTransaction> {
        let address = try accountId.toAddress(using: chainFormat)
        let initBuilder = EvmTransactionBuilder(address: address, chainId: evmChainId)
        let builder = try closure(initBuilder)

        let nonceWrapper = nonceProvider.getNonceWrapper(for: accountId, block: .pending)

        let buildOperation = ClosureOperation<EvmSignedTransaction> {
            let nonce = try nonceWrapper.targetOperation.extractNoCancellableResultData()

            let rawData = try builder
                .usingPrice(price)
                .usingNonce(nonce)
                .signing(using: { data in
                    try signer.sign(data, context: .evmTransaction).rawData()
                })
                .build()

            return EvmSignedTransaction(rawData: rawData, nonce: nonce)
        }

        buildOperation.addDependency(nonceWrapper.targetOperation)

        let dependencies = nonceWrapper.allOperations

        return CompoundOperationWrapper(targetOperation: buildOperation, dependencies: dependencies)
    }
}

// MARK: - EvmTransactionServiceProtocol

extension EvmTransactionService: EvmTransactionServiceProtocol {
    func estimateFee(
        _ closure: @escaping EvmTransactionBuilderClosure,
        runningIn queue: DispatchQueue,
        completion completionClosure: @escaping EvmEstimateFeeClosure
    ) {
        do {
            let address = try accountId.toAddress(using: chainFormat)
            let builder = EvmTransactionBuilder(address: address, chainId: evmChainId)
            let transaction = (try closure(builder)).buildTransaction()

            let gasEstimationWrapper = gasLimitProvider.getGasLimitWrapper(for: transaction)
            let defaultGasPriceWrapper = defaultGasPriceProvider.getGasPriceWrapper()
            let eip1559PriceWrapper = maxPriorityGasPriceProvider?.getEip1559PriceWrapper()

            let mapOperation = ClosureOperation<EvmFeeModel> {
                let gasLimit = try gasEstimationWrapper.targetOperation.extractNoCancellableResultData()
                let defaultGasPrice = try defaultGasPriceWrapper.targetOperation.extractNoCancellableResultData()
                let eip1559 = try? eip1559PriceWrapper?.targetOperation.extractNoCancellableResultData()

                return EvmFeeModel(
                    gasLimit: gasLimit,
                    defaultGasPrice: defaultGasPrice,
                    eip1559: eip1559
                )
            }

            mapOperation.addDependency(gasEstimationWrapper.targetOperation)
            mapOperation.addDependency(defaultGasPriceWrapper.targetOperation)

            if let eip1559PriceWrapper {
                mapOperation.addDependency(eip1559PriceWrapper.targetOperation)
            }

            mapOperation.completionBlock = {
                queue.async {
                    do {
                        let fee = try mapOperation.extractNoCancellableResultData()
                        completionClosure(.success(fee))
                    } catch {
                        completionClosure(.failure(error))
                    }
                }
            }

            let operations = gasEstimationWrapper.allOperations + defaultGasPriceWrapper.allOperations +
                (eip1559PriceWrapper?.allOperations ?? []) + [mapOperation]

            operationQueue.addOperations(operations, waitUntilFinished: false)
        } catch {
            dispatchInQueueWhenPossible(queue) {
                completionClosure(.failure(error))
            }
        }
    }

    func submit(
        _ closure: @escaping EvmTransactionBuilderClosure,
        price: EvmTransactionPrice,
        signer: SigningWrapperProtocol,
        runningIn queue: DispatchQueue,
        completion completionClosure: @escaping EvmTransactionSubmitClosure
    ) {
        do {
            let transactionWrapper = try createSignedTransactionWrapper(
                closure,
                price: price,
                signer: signer
            )

            let sendOperation = operationFactory.createSendTransactionOperation {
                try transactionWrapper.targetOperation.extractNoCancellableResultData().rawData
            }

            sendOperation.addDependency(transactionWrapper.targetOperation)

            sendOperation.completionBlock = {
                queue.async {
                    do {
                        let hash = try sendOperation.extractNoCancellableResultData()
                        completionClosure(.success(hash))
                    } catch {
                        completionClosure(.failure(error))
                    }
                }
            }

            let operations = transactionWrapper.allOperations + [sendOperation]

            operationQueue.addOperations(operations, waitUntilFinished: false)
        } catch {
            dispatchInQueueWhenPossible(queue) {
                completionClosure(.failure(error))
            }
        }
    }

    func createSubmissionWrapper(
        _ closure: @escaping EvmTransactionBuilderClosure,
        price: EvmTransactionPrice,
        signer: SigningWrapperProtocol,
        submissionGuard: TransactionSubmissionGuard?
    ) -> CompoundOperationWrapper<EvmSubmittedTransaction> {
        do {
            let signed = try createSignedTransactionWrapper(closure, price: price, signer: signer)
            let transactionWrapper = submissionGuard?.verifying(signed, operationQueue: operationQueue) ?? signed

            let sendOperation = operationFactory.createSendTransactionOperation {
                let transaction = try transactionWrapper.targetOperation.extractNoCancellableResultData()
                try submissionGuard?.check()
                return transaction.rawData
            }

            sendOperation.addDependency(transactionWrapper.targetOperation)

            let mapOperation = ClosureOperation<EvmSubmittedTransaction> { [accountId, logger, trustsNodeAnswers] in
                let signedTransaction = try transactionWrapper.targetOperation.extractNoCancellableResultData()

                let transactionHash = try signedTransaction.resolveHash(
                    from: sendOperation.result,
                    trustsNodeAnswers: trustsNodeAnswers,
                    logger: logger
                )

                return EvmSubmittedTransaction(
                    transactionHash: transactionHash,
                    sender: accountId,
                    nonce: signedTransaction.nonce
                )
            }

            mapOperation.addDependency(sendOperation)

            return CompoundOperationWrapper(
                targetOperation: mapOperation,
                dependencies: transactionWrapper.allOperations + [sendOperation]
            )
        } catch {
            return .createWithError(error)
        }
    }

    func sign(
        _ closure: @escaping EvmTransactionBuilderClosure,
        price: EvmTransactionPrice,
        signer: SigningWrapperProtocol,
        runningIn queue: DispatchQueue,
        completion completionClosure: @escaping EvmTransactionSignClosure
    ) {
        do {
            let transactionWrapper = try createSignedTransactionWrapper(
                closure,
                price: price,
                signer: signer
            )

            transactionWrapper.targetOperation.completionBlock = {
                queue.async {
                    do {
                        let txData = try transactionWrapper.targetOperation.extractNoCancellableResultData().rawData
                        completionClosure(.success(txData))
                    } catch {
                        completionClosure(.failure(error))
                    }
                }
            }

            operationQueue.addOperations(transactionWrapper.allOperations, waitUntilFinished: false)
        } catch {
            dispatchInQueueWhenPossible(queue) {
                completionClosure(.failure(error))
            }
        }
    }
}
