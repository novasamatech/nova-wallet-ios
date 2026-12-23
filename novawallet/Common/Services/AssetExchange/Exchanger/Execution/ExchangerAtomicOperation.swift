import Foundation
import Operation_iOS

final class ExchangerAtomicOperation: AnalyticsTracking {
    let payAsset: ChainAsset
    let receiveAsset: ChainAsset
    let operationArgs: AssetExchangeAtomicOperationArgs
    let context: ExchangerExecutionContext

    init(
        payAsset: ChainAsset,
        receiveAsset: ChainAsset,
        operationArgs: AssetExchangeAtomicOperationArgs,
        context: ExchangerExecutionContext
    ) {
        self.payAsset = payAsset
        self.receiveAsset = receiveAsset
        self.operationArgs = operationArgs
        self.context = context
    }
}

private extension ExchangerAtomicOperation {
    func createDepositHost() throws -> (ExchangerDepositHosting, AccountAddress) {
        let host = try context.depositHostFactory.createHost(for: payAsset)

        guard let senderAddress = host.senderAccount.toAddress() else {
            throw ExchangerExecutionError.noRefundAccount
        }

        return (host, senderAddress)
    }

    func createDepositRequest(amount: Balance, recipient: AccountAddress) -> ExchangerDepositRequest {
        ExchangerDepositRequest(
            chainAsset: payAsset,
            amount: amount,
            recipient: recipient,
            feeAsset: operationArgs.feeAsset,
            preservesAccount: operationArgs.isFirst && !payAsset.chain.isPureEvm
        )
    }

    func createPlan(for swapLimit: AssetExchangeSwapLimit) throws -> ExchangerExecutionPlan {
        let (host, refundAddress) = try createDepositHost()

        guard let payoutAddress = context.wallet.fetch(for: receiveAsset.chain.accountRequest())?.toAddress() else {
            throw ExchangerExecutionError.noReceiveAccount
        }

        let precision = payAsset.asset.precision
        let amount = ExchangerAmountFormatter.roundedDownToGrid(swapLimit.amountIn, precision: precision)

        _ = try ExchangerAmountFormatter.requestAmount(for: amount, precision: precision)

        let request = ExchangerOrderRequest(
            payAsset: payAsset,
            receiveAsset: receiveAsset,
            payAmount: amount,
            payoutAddress: payoutAddress,
            refundAddress: refundAddress
        )

        return ExchangerExecutionPlan(host: host, orderRequest: request)
    }

    func createOrderWrapper(
        for plan: ExchangerExecutionPlan,
        dependingOn feeWrapper: CompoundOperationWrapper<AssetExchangeOperationFee>
    ) -> CompoundOperationWrapper<ExchangerCreatedOrder> {
        let approval = plan.host.orderApproval
        let approvalOperation = ClosureOperation<Void> {
            _ = try feeWrapper.targetOperation.extractNoCancellableResultData()
            try approval?.preauthorize()
        }

        approvalOperation.addDependency(feeWrapper.targetOperation)

        let sendMark = ExchangerSendMark(validateSend: approval?.checkAuthorization)
        let creationWrapper = OperationCombiningService<ExchangerCreatedOrder>.compoundNonOptionalWrapper(
            operationQueue: context.operationQueue
        ) { [context] in
            try approvalOperation.extractNoCancellableResultData()
            try approval?.checkAuthorization()

            return context.apiClient.createOrderWrapper(for: plan.orderRequest, sendMark: sendMark)
        }

        creationWrapper.addDependency(operations: [approvalOperation])

        let mappingOperation = ClosureOperation<ExchangerCreatedOrder> { [context] in
            do {
                return try creationWrapper.targetOperation.extractNoCancellableResultData()
            } catch let error as ExchangerApiError {
                switch error {
                case .regionRefused:
                    context.availability.refuseRegion(for: sendMark)
                case .pairUnavailable:
                    context.availability.refreshCatalogueIfStale()
                default:
                    break
                }

                throw error
            }
        }

        mappingOperation.addDependency(creationWrapper.targetOperation)

        return creationWrapper
            .insertingHead(operations: [approvalOperation])
            .insertingTail(operation: mappingOperation)
    }

    func createPersistWrapper(
        for plan: ExchangerExecutionPlan,
        feeWrapper: CompoundOperationWrapper<AssetExchangeOperationFee>,
        orderWrapper: CompoundOperationWrapper<ExchangerCreatedOrder>
    ) -> CompoundOperationWrapper<ExchangerPersistedOrder> {
        let persistedOperation = ClosureOperation<ExchangerPersistedOrder> { [context, operationArgs] in
            let fee = try feeWrapper.targetOperation.extractNoCancellableResultData()

            return ExchangerPersistedOrder(
                createdOrder: try orderWrapper.targetOperation.extractNoCancellableResultData(),
                plan: plan,
                networkFee: fee.submissionFee.amountWithAsset.amount,
                context: context,
                operationArgs: operationArgs
            )
        }

        persistedOperation.addDependency(orderWrapper.targetOperation)

        let saveWrapper = OperationCombiningService<Void>.compoundNonOptionalWrapper(
            operationQueue: context.operationQueue
        ) { [context, operationArgs] in
            let persisted = try persistedOperation.extractNoCancellableResultData()

            return operationArgs.isFirst
                ? context.store.createSaveWrapper(for: persisted.record)
                : context.store.createAttachOrderWrapper(for: persisted.record)
        }

        saveWrapper.addDependency(operations: [persistedOperation])

        let registerOperation = ClosureOperation<ExchangerPersistedOrder> { [weak self, context] in
            try saveWrapper.targetOperation.extractNoCancellableResultData()

            let persisted = try persistedOperation.extractNoCancellableResultData()

            context.tracker.register(persisted.record)
            self?.trackAnalytics(persisted.analytics.orderCreatedEvent)

            return persisted
        }

        registerOperation.addDependency(saveWrapper.targetOperation)

        return saveWrapper
            .insertingHead(operations: [persistedOperation])
            .insertingTail(operation: registerOperation)
    }

    func createDepositWrapper(
        for plan: ExchangerExecutionPlan,
        persistWrapper: CompoundOperationWrapper<ExchangerPersistedOrder>
    ) -> CompoundOperationWrapper<AssetExchangeStepOutcome> {
        let depositWrapper = OperationCombiningService<ExchangerDepositOutcome>.compoundNonOptionalWrapper(
            operationQueue: context.operationQueue
        ) {
            let persisted = try persistWrapper.targetOperation.extractNoCancellableResultData()

            if let verificationError = persisted.verificationError {
                throw verificationError
            }

            let amount = persisted.order.payAmount.balance(precision: self.payAsset.asset.precision, rounding: .floor)

            let authorization = ExchangerDepositAuthorization(
                orderId: persisted.order.orderId,
                recordId: persisted.record.localId,
                tracker: self.context.tracker
            )

            return plan.host.createDepositWrapper(
                for: self.createDepositRequest(amount: amount, recipient: persisted.order.depositAddress),
                submissionGuard: authorization.submissionGuard
            )
        }

        depositWrapper.addDependency(wrapper: persistWrapper)

        let resultWrapper = OperationCombiningService<AssetExchangeStepOutcome>.compoundNonOptionalWrapper(
            operationQueue: context.operationQueue
        ) { [context] in
            let persisted = try persistWrapper.targetOperation.extractNoCancellableResultData()
            let outcome = try depositWrapper.targetOperation.extractNoCancellableResultData()

            return ExchangerDepositRecording(context: context).createRecordingWrapper(
                for: outcome,
                persisted: persisted
            )
        }

        resultWrapper.addDependency(wrapper: depositWrapper)

        return resultWrapper.insertingHead(operations: depositWrapper.allOperations)
    }
}

extension ExchangerAtomicOperation: AssetExchangeAtomicOperationProtocol {
    var swapLimit: AssetExchangeSwapLimit {
        operationArgs.swapLimit
    }

    func estimateFee() -> CompoundOperationWrapper<AssetExchangeOperationFee> {
        do {
            let (host, senderAddress) = try createDepositHost()

            return host.createFeeWrapper(
                for: createDepositRequest(amount: operationArgs.swapLimit.amountIn, recipient: senderAddress)
            )
        } catch {
            return .createWithError(error)
        }
    }

    func executeStepWrapper(
        for swapLimit: AssetExchangeSwapLimit,
        hasNextOperation _: Bool
    ) -> CompoundOperationWrapper<AssetExchangeStepOutcome> {
        let plan: ExchangerExecutionPlan

        do {
            plan = try createPlan(for: swapLimit)
        } catch {
            return .createWithError(AssetExchangeOperationFailure(wrapping: error))
        }

        // Funds safety: a deposit is built only from a created order that was verified and stored first.
        let feeWrapper = plan.host.createFeeWrapper(
            for: createDepositRequest(amount: plan.orderRequest.payAmount, recipient: plan.orderRequest.refundAddress)
        )
        let orderWrapper = createOrderWrapper(for: plan, dependingOn: feeWrapper)
        let persistWrapper = createPersistWrapper(for: plan, feeWrapper: feeWrapper, orderWrapper: orderWrapper)
        let depositWrapper = createDepositWrapper(for: plan, persistWrapper: persistWrapper)

        persistWrapper.addDependency(wrapper: orderWrapper)

        let resultOperation = ClosureOperation<AssetExchangeStepOutcome> {
            do {
                return try depositWrapper.targetOperation.extractNoCancellableResultData()
            } catch {
                throw AssetExchangeOperationFailure(wrapping: error)
            }
        }

        resultOperation.addDependency(depositWrapper.targetOperation)

        let dependencies = feeWrapper.allOperations + orderWrapper.allOperations + persistWrapper.allOperations

        return depositWrapper
            .insertingHead(operations: dependencies)
            .insertingTail(operation: resultOperation)
    }

    func executeWrapper(
        for _: AssetExchangeSwapLimit,
        hasNextOperation _: Bool
    ) -> CompoundOperationWrapper<AssetExchangeExecutedStep> {
        .createWithError(ExchangerExecutionError.handOffRequired)
    }

    func submitWrapper(for _: AssetExchangeSwapLimit) -> CompoundOperationWrapper<ExtrinsicSubmittedModel> {
        .createWithError(ExchangerExecutionError.delayedExecutionUnsupported)
    }

    func requiredAmountToGetAmountOut(
        _: @escaping () throws -> Balance
    ) -> CompoundOperationWrapper<Balance> {
        .createWithError(ExchangerExecutionError.continuationUnsupported)
    }
}
