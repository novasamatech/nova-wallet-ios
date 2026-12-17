import Foundation
import Operation_iOS
import BigInt

final class EvmGiftClaimInteractor: GiftClaimInteractor {
    let claimDescriptionFactory: EvmClaimableGiftDescriptionFactoryProtocol
    let claimOperationFactory: EvmGiftClaimFactoryProtocol

    let coordinator: EvmGiftSpendCoordinator
    let balanceQueryFactory: WalletRemoteQueryWrapperFactoryProtocol

    private var revision: UUID?
    private var spendKey: EvmGiftSpendKey {
        EvmGiftSpendKey(chainId: claimableGift.chainAssetId.chainId, accountId: claimableGift.accountId)
    }

    private let setupCall = CancellableCallStore()
    var lastFee: EvmFeeModel?
    var transferType: EvmTransferType?

    init(
        coordinator: EvmGiftSpendCoordinator,
        balanceQueryFactory: WalletRemoteQueryWrapperFactoryProtocol,
        claimDescriptionFactory: EvmClaimableGiftDescriptionFactoryProtocol,
        claimOperationFactory: EvmGiftClaimFactoryProtocol,
        chainRegistry: ChainRegistryProtocol,
        claimableGift: ClaimGiftPayload,
        walletOperationFactory: GiftClaimWalletOperationFactoryProtocol,
        walletListLocalSubscriptionFactory: WalletListLocalSubscriptionFactoryProtocol,
        logger: LoggerProtocol,
        totalAmount: BigUInt,
        operationQueue: OperationQueue
    ) {
        self.coordinator = coordinator
        self.balanceQueryFactory = balanceQueryFactory
        self.claimDescriptionFactory = claimDescriptionFactory
        self.claimOperationFactory = claimOperationFactory

        super.init(
            chainRegistry: chainRegistry,
            claimableGift: claimableGift,
            walletOperationFactory: walletOperationFactory,
            walletListLocalSubscriptionFactory: walletListLocalSubscriptionFactory,
            logger: logger,
            totalAmount: totalAmount,
            operationQueue: operationQueue
        )
    }

    deinit {
        setupCall.clear()
    }

    // MARK: - Override

    override func performSetup(with wallet: MetaAccountModel?) {
        setupCall.clear()
        lastFee = nil
        giftedWallet = nil
        presenter?.didInvalidateClaim { [weak self] in
            self?.performSetup(with: wallet)
        }

        setupTransferType()
        setupGift(selectedWallet: wallet)
    }

    override func claimGift(giftDescription: ClaimableGiftDescription) {
        guard let lastFee, let transferType else { return }

        guard let recipient = giftDescription.claimingAccountId else {
            presenter?.didReceive(GiftClaimError.claimingAccountNotFound)
            return
        }

        let submission = claimOperationFactory.createClaimWrapper(
            giftDescription: giftDescription,
            evmFee: lastFee,
            transferType: transferType
        )

        let timing = EvmTransactionMonitorTiming(chain: giftDescription.chainAsset.chain)
        guard let wrapper = coordinator.perform(
            .claim(recipient),
            for: spendKey,
            revision: revision,
            budget: timing.waitBudget,
            submission: submission
        ) else { return }

        execute(
            wrapper: wrapper,
            inOperationQueue: operationQueue,
            runningCallbackIn: .main
        ) { [weak self] result in
            switch result {
            case .success:
                self?.presenter?.didClaimSuccessfully()
            case .failure(GiftSpendError.insufficientFee):
                self?.lastFee = nil
                self?.giftedWallet = nil
                self?.presenter?.didReceive(GiftClaimError.feeExceedsGift)
            case .failure(EvmGiftSpendError.refreshRequired):
                self?.performSetup(with: self?.giftedWallet?.wallet)
            case let .failure(error):
                self?.presenter?.didReceive(error)
            }
        }
    }
}

// MARK: - Private

private extension EvmGiftClaimInteractor {
    func setupGift(selectedWallet: MetaAccountModel?) {
        guard let transferType else { return }

        revision = coordinator.revision(for: spendKey)
        let wrapper = createSetupWrapper(for: transferType, selectedWallet: selectedWallet)

        executeCancellable(
            wrapper: wrapper,
            inOperationQueue: operationQueue,
            backingCallIn: setupCall,
            runningCallbackIn: .main
        ) { [weak self] result in
            switch result {
            case let .success(setupResult):
                self?.giftedWallet = setupResult.claimSetupResult.giftedWallet
                self?.lastFee = setupResult.fee
                self?.presenter?.didReceive(setupResult.claimSetupResult)
            case let .failure(error):
                self?.presenter?.didReceive(error)
                self?.logger.error("Failed on setup: \(error)")
            }
        }
    }

    func createSetupWrapper(
        for transferType: EvmTransferType,
        selectedWallet: MetaAccountModel?
    ) -> CompoundOperationWrapper<GiftClaimSetupResult> {
        guard
            let chain = chainRegistry.getChain(for: spendKey.chainId),
            let asset = chain.chainAsset(for: claimableGift.chainAssetId.assetId)
        else { return .createWithError(ChainRegistryError.connectionUnavailable) }

        let balance = balanceQueryFactory.queryBalance(for: spendKey.accountId, chainAsset: asset)
        let wrapper = OperationCombiningService<GiftClaimSetupResult>.compoundNonOptionalWrapper(
            operationQueue: operationQueue
        ) { [weak self] in
            guard let self else { throw BaseOperationError.parentOperationCancelled }

            let amount = try balance.targetOperation.extractNoCancellableResultData().transferable
            return createDescriptionWrapper(for: transferType, selectedWallet: selectedWallet, amount: amount)
        }
        wrapper.addDependency(wrapper: balance)

        return wrapper.insertingHead(operations: balance.allOperations)
    }

    func createDescriptionWrapper(
        for transferType: EvmTransferType,
        selectedWallet: MetaAccountModel?,
        amount: BigUInt
    ) -> CompoundOperationWrapper<GiftClaimSetupResult> {
        let walletWrapper = walletOperationFactory.createWrapper(selectedWallet: selectedWallet)

        let claimGiftDescriptionOperation = claimDescriptionFactory.createDescription(
            for: claimableGift,
            giftAmountWithFee: amount,
            claimingWallet: { try walletWrapper.targetOperation.extractNoCancellableResultData().wallet },
            transferType: transferType
        )

        claimGiftDescriptionOperation.addDependency(walletWrapper.targetOperation)

        let resultOperation = ClosureOperation {
            let giftedWallet = try walletWrapper.targetOperation.extractNoCancellableResultData()
            let giftDescriptionAndFee = try claimGiftDescriptionOperation.extractNoCancellableResultData()

            return GiftClaimSetupResult(
                claimSetupResult: .init(
                    giftedWallet: giftedWallet,
                    giftDescription: giftDescriptionAndFee.0
                ),
                fee: giftDescriptionAndFee.1
            )
        }

        resultOperation.addDependency(claimGiftDescriptionOperation)

        return CompoundOperationWrapper(
            targetOperation: resultOperation,
            dependencies: [claimGiftDescriptionOperation] + walletWrapper.allOperations
        )
    }

    func setupTransferType() {
        guard
            let chain = chainRegistry.getChain(for: claimableGift.chainAssetId.chainId),
            let asset = chain.asset(for: claimableGift.chainAssetId.assetId)
        else { return }

        if asset.isEvmNative {
            transferType = .native
        } else if let address = asset.evmContractAddress, (try? address.toEthereumAccountId()) != nil {
            transferType = .erc20(address)
        } else {
            presenter?.didReceive(AccountAddressConversionError.invalidEthereumAddress)
        }
    }
}

private extension EvmGiftClaimInteractor {
    struct GiftClaimSetupResult {
        let claimSetupResult: GiftClaimInteractor.ClaimSetupResult
        let fee: EvmFeeModel
    }
}
