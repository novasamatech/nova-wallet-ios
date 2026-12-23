import Foundation
import Operation_iOS
import SubstrateSdk

enum ExchangerEvmDepositError: Error {
    case nonNativeFeeAsset
    case unsupportedAsset
    case unconfirmedTokenDeposit
    case reverted(transactionHash: String)
}

final class ExchangerEvmDepositHost {
    let senderAccount: ChainAccountResponse
    let chain: ChainModel
    let transactionService: EvmTransactionServiceProtocol
    let trackedSubmissionFactory: EvmTrackedSubmissionFactoryProtocol
    let trackingFacade: TransactionTrackingFacadeProtocol
    let persistenceFilter: ExtrinsicPersistenceFilterProtocol
    let operationQueue: OperationQueue

    private let signingWrapper: SigningWrapperProtocol
    private let transferCommandFactory = EvmTransferCommandFactory()

    init(
        senderAccount: ChainAccountResponse,
        chain: ChainModel,
        transactionService: EvmTransactionServiceProtocol,
        trackedSubmissionFactory: EvmTrackedSubmissionFactoryProtocol,
        trackingFacade: TransactionTrackingFacadeProtocol,
        signingWrapper: SigningWrapperProtocol,
        persistenceFilter: ExtrinsicPersistenceFilterProtocol,
        operationQueue: OperationQueue
    ) {
        self.senderAccount = senderAccount
        self.chain = chain
        self.transactionService = transactionService
        self.trackedSubmissionFactory = trackedSubmissionFactory
        self.trackingFacade = trackingFacade
        self.signingWrapper = signingWrapper
        self.persistenceFilter = persistenceFilter
        self.operationQueue = operationQueue
    }
}

private extension ExchangerEvmDepositHost {
    func transferType(for chainAsset: ChainAsset) throws -> EvmTransferType {
        if chainAsset.asset.isEvmNative {
            return .native
        }

        guard let contract = chainAsset.asset.evmContractAddress else {
            throw ExchangerEvmDepositError.unsupportedAsset
        }

        return .erc20(contract)
    }

    func createBuilderClosure(for request: ExchangerDepositRequest) throws -> EvmTransactionBuilderClosure {
        guard request.feeAsset == chain.utilityChainAssetId() else {
            throw ExchangerEvmDepositError.nonNativeFeeAsset
        }

        let type = try transferType(for: request.chainAsset)

        return { [transferCommandFactory] builder in
            try transferCommandFactory.addingTransferCommand(
                to: builder,
                amount: .concrete(value: request.amount),
                recipient: request.recipient,
                type: type
            ).0
        }
    }

    func createFeeModelWrapper(for request: ExchangerDepositRequest) -> CompoundOperationWrapper<EvmFeeModel> {
        let builderClosure: EvmTransactionBuilderClosure

        do {
            builderClosure = try createBuilderClosure(for: request)
        } catch {
            return .createWithError(error)
        }

        let operation = AsyncClosureOperation<EvmFeeModel> { [transactionService] completion in
            transactionService.estimateFee(builderClosure, runningIn: .global()) { result in
                completion(result)
            }
        }

        return CompoundOperationWrapper(targetOperation: operation)
    }

    func createHistoryDraft(for request: ExchangerDepositRequest, fee: Balance) -> EvmHistoryDraftClosure {
        { [persistenceFilter, senderAccount] transaction in
            let type = try self.transferType(for: request.chainAsset)

            guard persistenceFilter.canPersistExtrinsic(for: senderAccount) else {
                return nil
            }

            return PersistExtrinsicFactory.createTransferItem(
                source: type.transactionSource,
                chainAssetId: request.chainAsset.chainAssetId,
                details: PersistTransferDetails(
                    sender: try senderAccount.accountId.toAddress(using: request.chainAsset.chain.chainFormat),
                    receiver: request.recipient,
                    amount: request.amount,
                    txHash: try Data(hexString: transaction.transactionHash),
                    callPath: type.isNative ? .evmNativeTransfer : .erc20Tranfer,
                    fee: fee,
                    feeAssetId: nil,
                    nonce: transaction.nonce
                )
            )
        }
    }

    func createSubmissionWrapper(
        for request: ExchangerDepositRequest,
        feeModelWrapper: CompoundOperationWrapper<EvmFeeModel>,
        submissionGuard: TransactionSubmissionGuard
    ) -> CompoundOperationWrapper<EvmSubmittedTransaction> {
        OperationCombiningService<EvmSubmittedTransaction>.compoundNonOptionalWrapper(
            operationQueue: operationQueue
        ) {
            let feeModel = try feeModelWrapper.targetOperation.extractNoCancellableResultData()

            return self.trackedSubmissionFactory.submitAndTrackWrapper(
                try self.createBuilderClosure(for: request),
                price: feeModel.transactionPrice,
                signer: self.signingWrapper,
                submissionGuard: submissionGuard,
                historyDraft: self.createHistoryDraft(for: request, fee: feeModel.fee)
            )
        }
    }
}

extension ExchangerEvmDepositHost {
    static func outcome(
        for request: ExchangerDepositRequest,
        submission: Result<EvmSubmittedTransaction, Error>?,
        tracking: Result<TransactionTrackingResult, Error>?
    ) -> ExchangerDepositOutcome {
        let transaction: EvmSubmittedTransaction

        switch submission {
        case let .success(submitted):
            transaction = submitted
        case let .failure(EvmTrackedSubmissionError.beforeBroadcast(error)), let .failure(error):
            return .failed(txHash: nil, error: error)
        case .none:
            return .failed(txHash: nil, error: BaseOperationError.parentOperationCancelled)
        }

        let transactionHash = transaction.transactionHash

        switch tracking {
        case let .success(.resolved(.included(inclusion))):
            guard request.isConfirmed(by: inclusion, sender: transaction.sender) else {
                return .unconfirmed(txHash: transactionHash, reason: ExchangerEvmDepositError.unconfirmedTokenDeposit)
            }

            return .sent(txHash: transactionHash)
        case .success(.resolved(.includedFailed)):
            return .failed(
                txHash: transactionHash,
                error: ExchangerEvmDepositError.reverted(transactionHash: transactionHash)
            )
        case .success(.resolved(.dropped)):
            // Funds safety: dropped means another transaction took our nonce and ours has no receipt.
            return .failed(
                txHash: transactionHash,
                error: EvmTransactionMonitorError.dropped(transactionHash: transactionHash)
            )
        case .success(.stillPending):
            return .unconfirmed(
                txHash: transactionHash,
                reason: EvmTransactionMonitorError.stillPending(transactionHash: transactionHash)
            )
        case let .failure(error):
            return .unconfirmed(txHash: transactionHash, reason: error)
        case .none:
            return .unconfirmed(txHash: transactionHash, reason: BaseOperationError.parentOperationCancelled)
        }
    }

    static func operationFee(from feeModel: EvmFeeModel, feeAsset: ChainAssetId) -> AssetExchangeOperationFee {
        AssetExchangeOperationFee(
            extrinsicFee: ExtrinsicFee(amount: feeModel.reserve, payer: nil, weight: .zero),
            feeAsset: feeAsset
        )
    }
}

extension ExchangerEvmDepositHost: ExchangerDepositHosting {
    var orderApproval: ExchangerOrderApproving? {
        signingWrapper as? ExchangerOrderApproving
    }

    func createFeeWrapper(for request: ExchangerDepositRequest) -> CompoundOperationWrapper<AssetExchangeOperationFee> {
        var estimateRequest = request

        do {
            estimateRequest.recipient = try AccountId.nonzeroAccountId(of: chain.accountIdSize).toAddress(
                using: chain.chainFormat
            )
        } catch {
            return .createWithError(error)
        }

        let feeModelWrapper = createFeeModelWrapper(for: estimateRequest)

        let mappingOperation = ClosureOperation<AssetExchangeOperationFee> {
            let feeModel = try feeModelWrapper.targetOperation.extractNoCancellableResultData()

            return Self.operationFee(from: feeModel, feeAsset: request.feeAsset)
        }

        mappingOperation.addDependency(feeModelWrapper.targetOperation)

        return feeModelWrapper.insertingTail(operation: mappingOperation)
    }

    func createDepositWrapper(
        for request: ExchangerDepositRequest,
        submissionGuard: TransactionSubmissionGuard
    ) -> CompoundOperationWrapper<ExchangerDepositOutcome> {
        let feeModelWrapper = createFeeModelWrapper(for: request)
        let submissionWrapper = createSubmissionWrapper(
            for: request,
            feeModelWrapper: feeModelWrapper,
            submissionGuard: submissionGuard
        )

        submissionWrapper.addDependency(wrapper: feeModelWrapper)

        let budget = EvmTransactionMonitorTiming(chain: chain).waitBudget

        let trackingWrapper = OperationCombiningService<TransactionTrackingResult>.compoundNonOptionalWrapper(
            operationQueue: operationQueue
        ) { [chain, trackingFacade] in
            let transaction = try submissionWrapper.targetOperation.extractNoCancellableResultData()
            let key = TransactionTrackingKey(chainId: chain.chainId, transactionHash: transaction.transactionHash)

            return trackingFacade.createResultWrapper(for: key, budget: budget)
        }

        trackingWrapper.addDependency(wrapper: submissionWrapper)

        let outcomeOperation = ClosureOperation<ExchangerDepositOutcome> {
            Self.outcome(
                for: request,
                submission: submissionWrapper.targetOperation.result,
                tracking: trackingWrapper.targetOperation.result
            )
        }

        outcomeOperation.addDependency(trackingWrapper.targetOperation)

        return trackingWrapper
            .insertingHead(operations: feeModelWrapper.allOperations + submissionWrapper.allOperations)
            .insertingTail(operation: outcomeOperation)
    }
}

private extension ExchangerDepositRequest {
    func isConfirmed(by inclusion: TransactionInclusion, sender: AccountId) -> Bool {
        if chainAsset.asset.isEvmNative {
            return true
        }

        guard let contract = chainAsset.asset.evmContractAddress else {
            return false
        }

        return inclusion.transfers?.creditedAmount(
            contract: contract,
            sender: sender.toHex(includePrefix: true),
            receiver: recipient
        ) == amount
    }
}
