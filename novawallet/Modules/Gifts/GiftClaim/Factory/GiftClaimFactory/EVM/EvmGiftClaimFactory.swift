import Foundation
import Operation_iOS
import SubstrateSdk
import BigInt

final class EvmGiftClaimFactory {
    let coordinator: EvmGiftSpendCoordinator
    let balanceQueryFactory: WalletRemoteQueryWrapperFactoryProtocol
    let claimFactory: GiftClaimFactoryProtocol
    let signingWrapperFactory: SigningWrapperFactoryProtocol
    let transactionMonitorFactory: TransactionSubmitMonitorFactoryProtocol
    let transferCommandFactory: EvmTransferCommandFactory
    let operationQueue: OperationQueue

    init(
        coordinator: EvmGiftSpendCoordinator,
        balanceQueryFactory: WalletRemoteQueryWrapperFactoryProtocol,
        claimFactory: GiftClaimFactoryProtocol,
        signingWrapperFactory: SigningWrapperFactoryProtocol,
        transactionMonitorFactory: TransactionSubmitMonitorFactoryProtocol,
        transferCommandFactory: EvmTransferCommandFactory,
        operationQueue: OperationQueue
    ) {
        self.coordinator = coordinator
        self.balanceQueryFactory = balanceQueryFactory
        self.claimFactory = claimFactory
        self.signingWrapperFactory = signingWrapperFactory
        self.transactionMonitorFactory = transactionMonitorFactory
        self.transferCommandFactory = transferCommandFactory
        self.operationQueue = operationQueue
    }
}

// MARK: - Private

private extension EvmGiftClaimFactory {
    func createClaimWrapper(
        dependingOn giftWrapper: CompoundOperationWrapper<GiftModel>,
        amount: OnChainTransferAmount<BigUInt>,
        claimingAccountId: AccountId,
        evmFee: EvmFeeModel,
        transferType: EvmTransferType,
        chain: ChainModel
    ) -> CompoundOperationWrapper<Void> {
        let transactionClosure: EvmTransactionBuilderClosure = { [weak self] builder in
            guard let self else { throw BaseOperationError.parentOperationCancelled }

            let claimingAccountAddress = try claimingAccountId.toAddress(using: chain.chainFormat)

            let (newBuilder, _) = try transferCommandFactory.addingTransferCommand(
                to: builder,
                amount: amount,
                recipient: claimingAccountAddress,
                type: transferType
            )

            return newBuilder
        }

        let submissionWrapper = createSubmitAndMonitorWrapper(
            gift: { try giftWrapper.targetOperation.extractNoCancellableResultData() },
            evmFee: evmFee,
            transferType: transferType,
            chain: chain,
            transactionBuilderClosure: transactionClosure
        )
        let mapOperation = ClosureOperation {
            guard let result = submissionWrapper.targetOperation.result else {
                throw BaseOperationError.parentOperationCancelled
            }

            switch result {
            case let .success(submission):
                switch submission.status {
                case .success:
                    return
                case .failure:
                    throw GiftClaimError.giftClaimFailed(
                        claimingAccountId: claimingAccountId,
                        underlyingError: nil
                    )
                }
            case let .failure(error as GiftSpendError):
                throw error
            case let .failure(error):
                throw GiftClaimError.giftClaimFailed(
                    claimingAccountId: claimingAccountId,
                    underlyingError: error
                )
            }
        }

        mapOperation.addDependency(submissionWrapper.targetOperation)

        return CompoundOperationWrapper(
            targetOperation: mapOperation,
            dependencies: submissionWrapper.allOperations
        )
    }

    func createSubmitAndMonitorWrapper(
        gift: @escaping () throws -> GiftModel,
        evmFee: EvmFeeModel,
        transferType: EvmTransferType,
        chain: ChainModel,
        transactionBuilderClosure: @escaping EvmTransactionBuilderClosure
    ) -> CompoundOperationWrapper<EvmTransactionMonitorSubmission> {
        OperationCombiningService.compoundNonOptionalWrapper(operationQueue: operationQueue) {
            let giftModel = try gift()
            guard case .erc20 = transferType else {
                return self.submit(giftModel, evmFee: evmFee, builder: transactionBuilderClosure)
            }

            let gas = self.balanceQueryFactory.queryGiftGasBalance(for: giftModel.giftAccountId, chain: chain)
            let submission = OperationCombiningService<EvmTransactionMonitorSubmission>.compoundNonOptionalWrapper(
                operationQueue: self.operationQueue
            ) {
                let balance = try gas.targetOperation.extractNoCancellableResultData().transferable
                guard balance >= evmFee.reserve else { throw GiftSpendError.insufficientFee }

                return self.submit(giftModel, evmFee: evmFee, builder: transactionBuilderClosure)
            }

            submission.addDependency(wrapper: gas)
            return submission.insertingHead(operations: gas.allOperations)
        }
    }

    func submit(
        _ gift: GiftModel,
        evmFee: EvmFeeModel,
        builder: @escaping EvmTransactionBuilderClosure
    ) -> CompoundOperationWrapper<EvmTransactionMonitorSubmission> {
        let key = EvmGiftSpendKey(gift)
        let signingData = GiftSigningData(gift: gift, ethereumBased: true, cryptoType: .ethereumEcdsa)
        let signer = signingWrapperFactory.createSigningWrapper(giftSigningData: signingData)

        return transactionMonitorFactory.submitAndMonitorWrapper(
            builder,
            price: evmFee.transactionPrice,
            signer: signer,
            historyDraft: { _ in nil },
            onTracked: { [coordinator] transaction in
                coordinator.didTrack(transaction, for: key)
            }
        )
    }
}

// MARK: - EvmGiftClaimFactoryProtocol

extension EvmGiftClaimFactory: EvmGiftClaimFactoryProtocol {
    func createClaimWrapper(
        giftDescription: ClaimableGiftDescription,
        evmFee: EvmFeeModel,
        transferType: EvmTransferType
    ) -> CompoundOperationWrapper<Void> {
        guard let claimingAccountId = giftDescription.claimingAccountId else {
            return .createWithError(GiftClaimError.claimingAccountNotFound)
        }

        let claimWrapperProvider: GiftClaimWrapperProvider = { giftWrapper, _ in
            self.createClaimWrapper(
                dependingOn: giftWrapper,
                amount: giftDescription.amount,
                claimingAccountId: claimingAccountId,
                evmFee: evmFee,
                transferType: transferType,
                chain: giftDescription.chainAsset.chain
            )
        }

        return claimFactory.claimGift(
            using: giftDescription,
            claimWrapperProvider: claimWrapperProvider
        )
    }

    func createReclaimWrapper(
        gift: GiftModel,
        amount: BigUInt,
        claimingAccountId: AccountId,
        evmFee: EvmFeeModel,
        transferType: EvmTransferType
    ) -> CompoundOperationWrapper<Void> {
        let claimWrapperProvider: GiftClaimWrapperProvider = { giftWrapper, chainAsset in
            self.createClaimWrapper(
                dependingOn: giftWrapper,
                amount: .all(value: amount),
                claimingAccountId: claimingAccountId,
                evmFee: evmFee.forcingLegacy(),
                transferType: transferType,
                chain: chainAsset.chain
            )
        }

        return claimFactory.reclaimGift(
            gift,
            validateBalance: { balance in
                switch transferType {
                case .native:
                    let quote = GiftSpendQuote(amount: gift.amount, balance: balance, fee: evmFee, isNative: true)
                    try quote.validateReclaim(confirmedAmount: amount)
                case .erc20:
                    let available = min(gift.amount, balance)
                    guard available == amount else { throw GiftSpendError.amountChanged(available) }
                }
            },
            claimWrapperProvider: claimWrapperProvider
        )
    }
}
