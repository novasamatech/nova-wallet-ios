import Foundation
import Operation_iOS
import SubstrateSdk

final class ExchangerSubstrateDepositHost {
    let senderAccount: ChainAccountResponse
    let extrinsicOperationFactory: ExtrinsicOperationFactoryProtocol
    let submissionMonitorFactory: ExtrinsicSubmitMonitorFactoryProtocol
    let runtimeService: RuntimeProviderProtocol
    let assetStorageInfoFactory: AssetStorageInfoOperationFactoryProtocol
    let operationQueue: OperationQueue
    let watchBudget: TimeInterval

    private let signingWrapper: SigningWrapperProtocol
    private let transferCommandFactory = SubstrateTransferCommandFactory()

    init(
        senderAccount: ChainAccountResponse,
        extrinsicOperationFactory: ExtrinsicOperationFactoryProtocol,
        submissionMonitorFactory: ExtrinsicSubmitMonitorFactoryProtocol,
        signingWrapper: SigningWrapperProtocol,
        runtimeService: RuntimeProviderProtocol,
        assetStorageInfoFactory: AssetStorageInfoOperationFactoryProtocol,
        operationQueue: OperationQueue,
        watchBudget: TimeInterval = TimeInterval(MortalEraOperationFactory.mortalPeriod).seconds
    ) {
        self.senderAccount = senderAccount
        self.extrinsicOperationFactory = extrinsicOperationFactory
        self.submissionMonitorFactory = submissionMonitorFactory
        self.signingWrapper = signingWrapper
        self.runtimeService = runtimeService
        self.assetStorageInfoFactory = assetStorageInfoFactory
        self.operationQueue = operationQueue
        self.watchBudget = watchBudget
    }
}

private extension ExchangerSubstrateDepositHost {
    func createBuilderClosure(
        for request: ExchangerDepositRequest,
        storageInfo: AssetStorageInfo
    ) throws -> ExtrinsicBuilderClosure {
        let recipient = try request.recipient.toAccountId(using: request.chainAsset.chain.chainFormat)

        return { [transferCommandFactory] builder in
            try transferCommandFactory.addingTransferCommand(
                to: builder,
                amount: .concrete(value: request.amount),
                recipient: recipient,
                assetStorageInfo: storageInfo,
                preservingAccount: request.preservesAccount
            ).0
        }
    }

    func createStorageInfoWrapper(for request: ExchangerDepositRequest) -> CompoundOperationWrapper<AssetStorageInfo> {
        assetStorageInfoFactory.createStorageInfoWrapper(
            from: request.chainAsset.asset,
            runtimeProvider: runtimeService
        )
    }

    func createBuiltExtrinsicWrapper(
        for request: ExchangerDepositRequest
    ) -> CompoundOperationWrapper<ExtrinsicBuiltModel> {
        let storageInfoWrapper = createStorageInfoWrapper(for: request)

        let builtWrapper = OperationCombiningService<ExtrinsicBuiltModel>.compoundNonOptionalWrapper(
            operationQueue: operationQueue
        ) {
            let storageInfo = try storageInfoWrapper.targetOperation.extractNoCancellableResultData()
            let builderClosure = try self.createBuilderClosure(for: request, storageInfo: storageInfo)

            return self.extrinsicOperationFactory.buildExtrinsic(
                builderClosure,
                signer: self.signingWrapper,
                payingFeeIn: request.feeAsset
            )
        }

        builtWrapper.addDependency(wrapper: storageInfoWrapper)

        return builtWrapper.insertingHead(operations: storageInfoWrapper.allOperations)
    }

    func createHashOperation(
        for builtWrapper: CompoundOperationWrapper<ExtrinsicBuiltModel>
    ) -> BaseOperation<ExtrinsicHash> {
        let hashOperation = ClosureOperation<ExtrinsicHash> {
            let builtExtrinsic = try builtWrapper.targetOperation.extractNoCancellableResultData()

            return try Data(hexString: builtExtrinsic.extrinsic).blake2b32().toHex(includePrefix: true)
        }

        hashOperation.addDependency(builtWrapper.targetOperation)

        return hashOperation
    }

    func createMonitorOperation(
        for builtWrapper: CompoundOperationWrapper<ExtrinsicBuiltModel>,
        hashOperation: BaseOperation<ExtrinsicHash>,
        submissionGuard: TransactionSubmissionGuard
    ) -> BaseOperation<ExtrinsicMonitorSubmission> {
        AsyncClosureOperation<ExtrinsicMonitorSubmission> { completion in
            _ = try hashOperation.extractNoCancellableResultData()
            var builtExtrinsic = try builtWrapper.targetOperation.extractNoCancellableResultData()
            builtExtrinsic.submissionGuard = submissionGuard

            let monitorWrapper = self.submissionMonitorFactory.submitAndMonitorWrapper(
                builtExtrinsic: builtExtrinsic,
                matchingEvents: nil,
                completingOn: .inBlock
            )

            execute(
                wrapper: monitorWrapper,
                inOperationQueue: self.operationQueue,
                runningCallbackIn: nil,
                callbackClosure: completion
            )

            let watchEnd = DispatchTime.now() + self.watchBudget

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: watchEnd) { [weak monitorWrapper] in
                monitorWrapper?.cancel()
            }
        }
    }
}

extension ExchangerSubstrateDepositHost {
    static func outcome(
        hash: Result<ExtrinsicHash, Error>?,
        monitor: Result<ExtrinsicMonitorSubmission, Error>?
    ) -> ExchangerDepositOutcome {
        let txHash: ExtrinsicHash

        switch hash {
        case let .success(localHash):
            txHash = localHash
        case let .failure(error):
            return .failed(txHash: nil, error: error)
        case .none:
            return .failed(txHash: nil, error: BaseOperationError.parentOperationCancelled)
        }

        // Funds safety: past the send boundary only a failed dispatch in a block is definitive.
        switch monitor {
        case let .success(submission):
            switch submission.status {
            case .success:
                return .sent(txHash: txHash)
            case let .failure(failure):
                return .failed(txHash: txHash, error: failure.error)
            }
        case let .failure(error as TransactionSubmissionGuard.Rejected):
            return .failed(txHash: nil, error: error)
        case let .failure(error):
            return .unconfirmed(txHash: txHash, reason: error)
        case .none:
            return .unconfirmed(txHash: txHash, reason: BaseOperationError.parentOperationCancelled)
        }
    }
}

extension ExchangerSubstrateDepositHost: ExchangerDepositHosting {
    var orderApproval: ExchangerOrderApproving? {
        signingWrapper as? ExchangerOrderApproving
    }

    func createFeeWrapper(for request: ExchangerDepositRequest) -> CompoundOperationWrapper<AssetExchangeOperationFee> {
        let storageInfoWrapper = createStorageInfoWrapper(for: request)

        let feeWrapper = OperationCombiningService<ExtrinsicFeeProtocol>.compoundNonOptionalWrapper(
            operationQueue: operationQueue
        ) {
            let storageInfo = try storageInfoWrapper.targetOperation.extractNoCancellableResultData()
            let builderClosure = try self.createBuilderClosure(for: request, storageInfo: storageInfo)

            return self.extrinsicOperationFactory.estimateFeeOperation(builderClosure, payingIn: request.feeAsset)
        }

        feeWrapper.addDependency(wrapper: storageInfoWrapper)

        let mappingOperation = ClosureOperation<AssetExchangeOperationFee> {
            let extrinsicFee = try feeWrapper.targetOperation.extractNoCancellableResultData()

            return AssetExchangeOperationFee(extrinsicFee: extrinsicFee, feeAsset: request.feeAsset)
        }

        mappingOperation.addDependency(feeWrapper.targetOperation)

        return feeWrapper
            .insertingHead(operations: storageInfoWrapper.allOperations)
            .insertingTail(operation: mappingOperation)
    }

    func createDepositWrapper(
        for request: ExchangerDepositRequest,
        submissionGuard: TransactionSubmissionGuard
    ) -> CompoundOperationWrapper<ExchangerDepositOutcome> {
        let builtWrapper = submissionGuard.verifying(
            createBuiltExtrinsicWrapper(for: request),
            operationQueue: operationQueue
        )
        let hashOperation = createHashOperation(for: builtWrapper)
        let monitorOperation = createMonitorOperation(
            for: builtWrapper,
            hashOperation: hashOperation,
            submissionGuard: submissionGuard
        )

        monitorOperation.addDependency(hashOperation)

        let outcomeOperation = ClosureOperation<ExchangerDepositOutcome> {
            Self.outcome(hash: hashOperation.result, monitor: monitorOperation.result)
        }

        outcomeOperation.addDependency(monitorOperation)

        return builtWrapper
            .insertingTail(operation: hashOperation)
            .insertingTail(operation: monitorOperation)
            .insertingTail(operation: outcomeOperation)
    }
}
