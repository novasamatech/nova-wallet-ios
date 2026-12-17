import Foundation
import BigInt
import Operation_iOS

final class EvmGiftReclaimWrapperFactory: GiftReclaimStatusUpdating {
    let chainRegistry: ChainRegistryProtocol
    let giftRepository: AnyDataProviderRepository<GiftModel>
    let walletChecker: GiftReclaimWalletCheckerProtocol
    let claimOperationFactory: EvmGiftClaimFactoryProtocol
    let transactionService: EvmTransactionServiceProtocol
    let transferCommandFactory: EvmTransferCommandFactory
    let operationQueue: OperationQueue
    let balanceQueryFactory: WalletRemoteQueryWrapperFactoryProtocol
    let workingQueue: DispatchQueue

    init(
        chainRegistry: ChainRegistryProtocol,
        giftRepository: AnyDataProviderRepository<GiftModel>,
        walletChecker: GiftReclaimWalletCheckerProtocol,
        claimOperationFactory: EvmGiftClaimFactoryProtocol,
        transactionService: EvmTransactionServiceProtocol,
        transferCommandFactory: EvmTransferCommandFactory,
        operationQueue: OperationQueue,
        balanceQueryFactory: WalletRemoteQueryWrapperFactoryProtocol,
        workingQueue: DispatchQueue
    ) {
        self.chainRegistry = chainRegistry
        self.giftRepository = giftRepository
        self.walletChecker = walletChecker
        self.claimOperationFactory = claimOperationFactory
        self.transactionService = transactionService
        self.transferCommandFactory = transferCommandFactory
        self.operationQueue = operationQueue
        self.balanceQueryFactory = balanceQueryFactory
        self.workingQueue = workingQueue
    }
}

// MARK: - Private

private extension EvmGiftReclaimWrapperFactory {
    func transferType(for asset: AssetModel) throws -> EvmTransferType {
        if asset.isEvmNative {
            return .native
        }

        guard let contract = asset.evmContractAddress, (try? contract.toEthereumAccountId()) != nil else {
            throw AccountAddressConversionError.invalidEthereumAddress
        }

        return .erc20(contract)
    }

    func createBuilderClosure(
        for gift: GiftModel,
        recipientAccountId: AccountId,
        transferType: EvmTransferType,
        chainAsset: ChainAsset
    ) -> EvmTransactionBuilderClosure {
        { [weak self] builder in
            guard let self else { throw BaseOperationError.parentOperationCancelled }

            let recipientAccountAddress = try recipientAccountId.toAddress(
                using: chainAsset.chain.chainFormat
            )

            let (newBuilder, _) = try transferCommandFactory.addingTransferCommand(
                to: builder,
                amount: .all(value: gift.amount),
                recipient: recipientAccountAddress,
                type: transferType
            )

            return newBuilder
        }
    }

    func createFeeOperation(
        for gift: GiftModel,
        recipientAccountId: AccountId,
        transferType: EvmTransferType,
        chainAsset: ChainAsset
    ) -> BaseOperation<EvmFeeModel> {
        AsyncClosureOperation { completion in
            let builderClosure = self.createBuilderClosure(
                for: gift,
                recipientAccountId: recipientAccountId,
                transferType: transferType,
                chainAsset: chainAsset
            )

            self.transactionService.estimateFee(
                builderClosure,
                runningIn: self.workingQueue
            ) { result in
                switch result {
                case let .success(fee):
                    completion(.success(fee))
                case let .failure(error):
                    completion(.failure(error))
                }
            }
        }
    }
}

// MARK: - GiftReclaimWrapperFactoryProtocol

extension EvmGiftReclaimWrapperFactory: GiftReclaimWrapperFactoryProtocol {
    func quoteGift(
        _ gift: GiftModel,
        selectedWallet: MetaAccountModel
    ) -> CompoundOperationWrapper<GiftSpendQuote> {
        do {
            let chain = try chainRegistry.getChainOrError(for: gift.chainAssetId.chainId)
            let chainAsset = try chain.chainAssetOrError(for: gift.chainAssetId.assetId)
            let recipient = try walletChecker.findGiftRecipientAccount(for: chain, in: selectedWallet)
            let feeOperation = createFeeOperation(
                for: gift,
                recipientAccountId: recipient,
                transferType: try transferType(for: chainAsset.asset),
                chainAsset: chainAsset
            )
            let balance = balanceQueryFactory.queryBalance(for: gift.giftAccountId, chainAsset: chainAsset)
            let result = ClosureOperation {
                try GiftSpendQuote(
                    amount: gift.amount,
                    balance: balance.targetOperation.extractNoCancellableResultData().transferable,
                    fee: feeOperation.extractNoCancellableResultData(),
                    isNative: chainAsset.asset.isEvmNative
                )
            }

            result.addDependency(feeOperation)
            result.addDependency(balance.targetOperation)

            return balance.insertingHead(operations: [feeOperation]).insertingTail(operation: result)
        } catch {
            return .createWithError(error)
        }
    }

    func reclaimGift(
        _ gift: GiftModel,
        selectedWallet: MetaAccountModel,
        confirmedAmount: BigUInt
    ) -> CompoundOperationWrapper<Void> {
        let quote = quoteGift(gift, selectedWallet: selectedWallet)
        let reclaim = OperationCombiningService<Void>.compoundNonOptionalWrapper(operationQueue: operationQueue) {
            let refreshed = try quote.targetOperation.extractNoCancellableResultData()

            guard let fee = refreshed.fee, refreshed.reclaimAmount > 0 else {
                throw GiftSpendError.insufficientFee
            }

            guard refreshed.reclaimAmount == confirmedAmount else {
                throw GiftSpendError.amountChanged(refreshed.reclaimAmount)
            }

            let chain = try self.chainRegistry.getChainOrError(for: gift.chainAssetId.chainId)
            let recipient = try self.walletChecker.findGiftRecipientAccount(for: chain, in: selectedWallet)

            let asset = try chain.chainAssetOrError(for: gift.chainAssetId.assetId).asset

            return self.claimOperationFactory.createReclaimWrapper(
                gift: gift,
                amount: confirmedAmount,
                claimingAccountId: recipient,
                evmFee: fee,
                transferType: try self.transferType(for: asset)
            )
        }
        let statusUpdate = createPersistedStatusUpdateOperation(for: gift, dependingOn: reclaim)

        reclaim.addDependency(wrapper: quote)
        statusUpdate.addDependency(reclaim.targetOperation)

        return reclaim.insertingHead(operations: quote.allOperations).insertingTail(operation: statusUpdate)
    }
}
