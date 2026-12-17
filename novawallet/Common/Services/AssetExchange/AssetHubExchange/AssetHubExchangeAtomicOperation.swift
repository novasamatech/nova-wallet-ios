import Foundation
import Operation_iOS

final class AssetHubExchangeAtomicOperation {
    let host: AssetHubExchangeHostProtocol
    let edge: any AssetExchangableGraphEdge
    let operationArgs: AssetExchangeAtomicOperationArgs

    init(
        host: AssetHubExchangeHostProtocol,
        operationArgs: AssetExchangeAtomicOperationArgs,
        edge: any AssetExchangableGraphEdge
    ) {
        self.host = host
        self.operationArgs = operationArgs
        self.edge = edge
    }
}

extension AssetHubExchangeAtomicOperation {
    static func guaranteedNetAmountOut(for params: AssetHubExchangeSwapParams) -> Balance {
        let palletBound: Balance

        switch params.swap {
        case let .exactIn(call):
            palletBound = call.amountOutMin
        case let .exactOut(call):
            palletBound = call.amountOut
        }

        return palletBound.subtractOrZero(params.commission?.amount ?? 0)
    }

    static func shouldWaiveCommission(on error: Error) -> Bool {
        switch error as? AssetHubExchangePreparationError {
        case .invalidCommission, .netOutputBelowMinimum:
            return true
        case .recipientUnavailable, .invalidSlippage, .unsupportedStorage, .runtimeCallUnavailable, .none:
            return false
        }
    }

    static func shouldUseGuaranteedBound(on error: Error) -> Bool {
        switch error as? AssetHubExchangeEventError {
        case .missingOrAmbiguousSwap, .missingOrAmbiguousCommission, .unexpectedCommissionAmount, .outputUnderflow:
            return true
        case .swapNotDispatched, .unexpectedOrigin:
            return false
        case .none:
            return error as? AssetHubExchangePreparationError == .unsupportedStorage
        }
    }
}

private extension AssetHubExchangeAtomicOperation {
    func createParamsWrapper(
        for swapLimit: AssetExchangeSwapLimit,
        commission: AssetExchangeCommission?
    ) -> CompoundOperationWrapper<AssetHubExchangeSwapParams> {
        let callArgs = AssetConversion.CallArgs(
            assetIn: edge.origin,
            amountIn: swapLimit.amountIn,
            assetOut: edge.destination,
            amountOut: swapLimit.amountOut,
            receiver: host.selectedAccount.accountId,
            direction: swapLimit.direction,
            slippage: swapLimit.slippage
        )

        return host.extrinsicParamsFactory.createOperationWrapper(
            callArgs: callArgs,
            commission: commission
        )
    }

    func createParamsWrapper(
        for swapLimit: AssetExchangeSwapLimit
    ) -> CompoundOperationWrapper<AssetHubExchangeSwapParams> {
        createParamsWrapper(for: swapLimit, commission: operationArgs.commission)
    }

    func createWaivableParamsWrapper(
        for swapLimit: AssetExchangeSwapLimit
    ) -> CompoundOperationWrapper<AssetHubExchangeSwapParams> {
        let chargedWrapper = createParamsWrapper(for: swapLimit, commission: operationArgs.commission)

        let resolvingWrapper: CompoundOperationWrapper<AssetHubExchangeSwapParams>
        resolvingWrapper = OperationCombiningService.compoundNonOptionalWrapper(
            operationQueue: host.operationQueue
        ) {
            do {
                let params = try chargedWrapper.targetOperation.extractNoCancellableResultData()

                return .createWithResult(params)
            } catch {
                guard Self.shouldWaiveCommission(on: error) else {
                    throw error
                }

                self.host.logger.error(
                    "Commission no longer fits the rescaled swap, collecting nothing: \(error)"
                )

                return self.createParamsWrapper(for: swapLimit, commission: nil)
            }
        }

        resolvingWrapper.addDependency(wrapper: chargedWrapper)

        return resolvingWrapper.insertingHead(operations: chargedWrapper.allOperations)
    }

    func createSubmissionWrapper(
        for params: AssetHubExchangeSwapParams,
        completingOn completion: ExtrinsicMonitorCompletion
    ) -> ExtrinsicSubmitMonitorWrapper {
        host.submissionMonitorFactory.submitAndMonitorWrapper(
            extrinsicBuilderClosure: { builder in
                try AssetHubExchangeExtrinsicConverter.addingOperation(from: params, builder: builder)
            },
            payingIn: operationArgs.feeAsset,
            signer: host.signingWrapper,
            matchingEvents: AssetConversionEventsMatching(commissionStorageInfo: params.commission?.assetStorageInfo),
            completingOn: completion
        )
    }

    func extractOrigin(from sender: ExtrinsicSenderResolution) -> AccountId {
        switch sender {
        case let .current(account):
            return account.accountId
        case let .delegate(resolution):
            return resolution.delegatedAccount.accountId
        }
    }

    func createMeasuringWrapper(
        for params: AssetHubExchangeSwapParams,
        submissionWrapper: CompoundOperationWrapper<ExtrinsicMonitorSubmission>
    ) -> CompoundOperationWrapper<AssetExchangeExecutedStep> {
        let codingFactoryOperation = host.runtimeService.fetchCoderFactoryOperation()

        let mappingOperation = ClosureOperation<AssetExchangeExecutedStep> {
            let submission = try submissionWrapper.targetOperation.extractNoCancellableResultData()

            switch submission.status {
            case let .failure(failure):
                throw failure.error
            case let .success(success):
                let codingFactory = try codingFactoryOperation.extractNoCancellableResultData()
                let parser = AssetConversionEventParser(logger: self.host.logger)

                var amountIn: Balance?

                do {
                    let measurement = try parser.measure(
                        from: success.interestedEvents,
                        verification: params.verification,
                        origin: self.extractOrigin(from: submission.extrinsicSubmittedModel.sender),
                        using: codingFactory
                    ) { amountIn = $0 }

                    return AssetExchangeExecutedStep(
                        amountOut: measurement.netAmountOut,
                        txHash: submission.extrinsicSubmittedModel.txHash,
                        amountIn: measurement.amountIn
                    )
                } catch {
                    guard Self.shouldUseGuaranteedBound(on: error) else {
                        throw error
                    }

                    let guaranteed = Self.guaranteedNetAmountOut(for: params)

                    self.host.logger.error(
                        "Swap executed but output unverified (\(error)), using \(String(guaranteed))"
                    )

                    return AssetExchangeExecutedStep(
                        amountOut: guaranteed,
                        txHash: submission.extrinsicSubmittedModel.txHash,
                        amountIn: amountIn,
                        isOutputVerified: false
                    )
                }
            }
        }

        mappingOperation.addDependency(submissionWrapper.targetOperation)
        mappingOperation.addDependency(codingFactoryOperation)

        return submissionWrapper
            .insertingHead(operations: [codingFactoryOperation])
            .insertingTail(operation: mappingOperation)
    }
}

extension AssetHubExchangeAtomicOperation: AssetExchangeAtomicOperationProtocol {
    func estimateFee() -> CompoundOperationWrapper<AssetExchangeOperationFee> {
        let paramsWrapper = createParamsWrapper(for: operationArgs.swapLimit)

        let feeWrapper: CompoundOperationWrapper<ExtrinsicFeeProtocol>
        feeWrapper = OperationCombiningService.compoundNonOptionalWrapper(
            operationQueue: host.operationQueue
        ) {
            let params = try paramsWrapper.targetOperation.extractNoCancellableResultData()

            return self.host.extrinsicOperationFactory.estimateFeeOperation({ builder in
                try AssetHubExchangeExtrinsicConverter.addingOperation(from: params, builder: builder)
            }, payingIn: self.operationArgs.feeAsset)
        }

        feeWrapper.addDependency(wrapper: paramsWrapper)

        let mappingOperation = ClosureOperation<AssetExchangeOperationFee> {
            let extrinsicFee = try feeWrapper.targetOperation.extractNoCancellableResultData()

            return AssetExchangeOperationFee(extrinsicFee: extrinsicFee, feeAsset: self.operationArgs.feeAsset)
        }

        mappingOperation.addDependency(feeWrapper.targetOperation)

        return feeWrapper
            .insertingHead(operations: paramsWrapper.allOperations)
            .insertingTail(operation: mappingOperation)
    }

    func executeWrapper(
        for swapLimit: AssetExchangeSwapLimit,
        hasNextOperation: Bool
    ) -> CompoundOperationWrapper<AssetExchangeExecutedStep> {
        let paramsWrapper = createWaivableParamsWrapper(for: swapLimit)

        let executionWrapper: CompoundOperationWrapper<AssetExchangeExecutedStep>
        executionWrapper = OperationCombiningService.compoundNonOptionalWrapper(
            operationQueue: host.operationQueue
        ) {
            let params = try paramsWrapper.targetOperation.extractNoCancellableResultData()

            let monitor = self.createSubmissionWrapper(
                for: params,
                completingOn: hasNextOperation ? .finalized : .inBlock
            )

            return self.createMeasuringWrapper(
                for: params,
                submissionWrapper: monitor.monitorWrapper
            )
            .failingWithSubmissionStage { monitor.submissionOperation.submittedTxHash }
        }

        executionWrapper.addDependency(wrapper: paramsWrapper)

        return executionWrapper.insertingHead(operations: paramsWrapper.allOperations)
    }

    func submitWrapper(
        for swapLimit: AssetExchangeSwapLimit
    ) -> CompoundOperationWrapper<ExtrinsicSubmittedModel> {
        let paramsWrapper = createParamsWrapper(for: swapLimit)

        let submissionWrapper: CompoundOperationWrapper<ExtrinsicSubmittedModel>
        submissionWrapper = OperationCombiningService.compoundNonOptionalWrapper(
            operationQueue: host.operationQueue
        ) {
            let params = try paramsWrapper.targetOperation.extractNoCancellableResultData()

            let monitorWrapper = self.createSubmissionWrapper(for: params, completingOn: .inBlock).monitorWrapper

            let measuringWrapper = self.createMeasuringWrapper(
                for: params,
                submissionWrapper: monitorWrapper
            )

            let mappingOperation = ClosureOperation<ExtrinsicSubmittedModel> {
                let submission = try monitorWrapper.targetOperation.extractNoCancellableResultData()

                switch submission.status {
                case let .failure(failure):
                    throw failure.error
                case .success:
                    if !submission.extrinsicSubmittedModel.sender.delayedCallExecution() {
                        _ = try measuringWrapper.targetOperation.extractNoCancellableResultData()
                    }

                    return submission.extrinsicSubmittedModel
                }
            }

            mappingOperation.addDependency(monitorWrapper.targetOperation)
            mappingOperation.addDependency(measuringWrapper.targetOperation)

            return measuringWrapper.insertingTail(operation: mappingOperation)
        }

        submissionWrapper.addDependency(wrapper: paramsWrapper)

        return submissionWrapper.insertingHead(operations: paramsWrapper.allOperations)
    }

    func requiredAmountToGetAmountOut(
        _ amountOutClosure: @escaping () throws -> Balance
    ) -> CompoundOperationWrapper<Balance> {
        OperationCombiningService.compoundNonOptionalWrapper(
            operationQueue: host.operationQueue
        ) {
            let amountOut = try amountOutClosure()

            return self.edge.quote(amount: amountOut, direction: .buy)
        }
    }

    var swapLimit: AssetExchangeSwapLimit {
        operationArgs.swapLimit
    }
}
