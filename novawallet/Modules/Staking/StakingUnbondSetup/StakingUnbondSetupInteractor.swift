import Keystore_iOS
import Operation_iOS
import BigInt
import SubstrateSdk
import Foundation

final class StakingUnbondSetupInteractor: RuntimeConstantFetching, AccountFetching,
    StakingDurationFetching {
    weak var presenter: StakingUnbondSetupInteractorOutputProtocol?

    let selectedAccount: ChainAccountResponse
    let chainAsset: ChainAsset
    let chainRegistry: ChainRegistryProtocol
    let stakingLocalSubscriptionFactory: StakingLocalSubscriptionFactoryProtocol
    let walletLocalSubscriptionFactory: WalletLocalSubscriptionFactoryProtocol
    let priceLocalSubscriptionFactory: PriceProviderFactoryProtocol
    let stakingDurationOperationFactory: StakingDurationOperationFactoryProtocol
    let unstakingDurationFactory: UnstakingDurationOperationMaking
    let extrinsicServiceFactory: ExtrinsicServiceFactoryProtocol
    let accountRepositoryFactory: AccountRepositoryFactoryProtocol
    let feeProxy: ExtrinsicFeeProxyProtocol
    let operationQueue: OperationQueue

    private(set) var controllerFee = StakingControllerFeeState(clearsFeeOnControllerChange: true)
    var controllerId: AccountId? { controllerFee.controllerId }

    private var stashItemProvider: StreamableProvider<StashItem>?
    private var ledgerProvider: AnyDataProvider<DecodedLedgerInfo>?
    private var balanceProvider: StreamableProvider<AssetBalance>?
    private var priceProvider: StreamableProvider<PriceData>?

    private var extrinisicService: ExtrinsicServiceProtocol?

    private lazy var callFactory = SubstrateCallFactory()

    init(
        selectedAccount: ChainAccountResponse,
        chainAsset: ChainAsset,
        chainRegistry: ChainRegistryProtocol,
        stakingLocalSubscriptionFactory: StakingLocalSubscriptionFactoryProtocol,
        walletLocalSubscriptionFactory: WalletLocalSubscriptionFactoryProtocol,
        priceLocalSubscriptionFactory: PriceProviderFactoryProtocol,
        stakingDurationOperationFactory: StakingDurationOperationFactoryProtocol,
        unstakingDurationFactory: UnstakingDurationOperationMaking,
        extrinsicServiceFactory: ExtrinsicServiceFactoryProtocol,
        accountRepositoryFactory: AccountRepositoryFactoryProtocol,
        feeProxy: ExtrinsicFeeProxyProtocol,
        operationQueue: OperationQueue,
        currencyManager: CurrencyManagerProtocol
    ) {
        self.selectedAccount = selectedAccount
        self.chainAsset = chainAsset
        self.chainRegistry = chainRegistry
        self.stakingLocalSubscriptionFactory = stakingLocalSubscriptionFactory
        self.walletLocalSubscriptionFactory = walletLocalSubscriptionFactory
        self.priceLocalSubscriptionFactory = priceLocalSubscriptionFactory
        self.stakingDurationOperationFactory = stakingDurationOperationFactory
        self.unstakingDurationFactory = unstakingDurationFactory
        self.extrinsicServiceFactory = extrinsicServiceFactory
        self.accountRepositoryFactory = accountRepositoryFactory
        self.feeProxy = feeProxy
        self.operationQueue = operationQueue
        self.currencyManager = currencyManager
    }

    private func provideUnstakingVariant(for stash: AccountAddress) {
        let wrapper = unstakingDurationFactory.createStashDurationVariantWrapper(
            for: { try stash.toAccountId() },
            chainId: chainAsset.chain.chainId
        )

        execute(
            wrapper: wrapper,
            inOperationQueue: operationQueue,
            runningCallbackIn: .main
        ) { [weak self] result in
            self?.presenter?.didReceiveUnstakingVariant(result: result)
        }
    }

    func handleControllerMetaAccount(response: MetaChainAccountResponse) {
        let chain = chainAsset.chain

        extrinisicService = extrinsicServiceFactory.createService(
            account: response.chainAccount,
            chain: chain
        )

        estimateFee()
    }
}

extension StakingUnbondSetupInteractor: StakingUnbondSetupInteractorInputProtocol {
    func setup() {
        if let address = selectedAccount.toAddress() {
            stashItemProvider = subscribeStashItemProvider(for: address, chainId: chainAsset.chain.chainId)
        } else {
            presenter?.didReceiveStashItem(result: .failure(ChainAccountFetchingError.accountNotExists))
        }

        if let priceId = chainAsset.asset.priceId {
            priceProvider = subscribeToPrice(for: priceId, currency: selectedCurrency)
        } else {
            presenter?.didReceivePriceData(result: .success(nil))
        }

        fetchStakingDuration(
            operationFactory: stakingDurationOperationFactory,
            operationQueue: operationQueue
        ) { [weak self] result in
            self?.presenter?.didReceiveStakingDuration(result: result)
        }

        if let runtimeService = chainRegistry.getRuntimeProvider(for: chainAsset.chain.chainId) {
            fetchConstant(
                for: .existentialDeposit,
                runtimeCodingService: runtimeService,
                operationQueue: operationQueue
            ) { [weak self] (result: Result<BigUInt, Error>) in
                self?.presenter?.didReceiveExistentialDeposit(result: result)
            }
        } else {
            let error = ChainRegistryError.runtimeMetadaUnavailable
            presenter?.didReceiveExistentialDeposit(result: .failure(error))
            presenter?.didReceiveStakingDuration(result: .failure(error))
        }

        feeProxy.delegate = self
    }

    func estimateFee() {
        guard let controllerId,
              let extrinsicService = extrinisicService,
              let amount = StakingConstants.feeEstimation.toSubstrateAmount(
                  precision: chainAsset.assetDisplayInfo.assetPrecision
              ) else {
            return
        }

        let unbondCall = callFactory.unbond(amount: amount)
        let setPayeeCall = callFactory.setPayee(for: .stash)
        let chillCall = callFactory.chill()

        feeProxy.estimateFee(using: extrinsicService, reuseIdentifier: controllerId.toHex()) { builder in
            try builder.adding(call: chillCall).adding(call: unbondCall).adding(call: setPayeeCall)
        }
    }
}

extension StakingUnbondSetupInteractor: StakingLocalStorageSubscriber, StakingLocalSubscriptionHandler,
    AnyProviderAutoCleaning {
    func handleStashItem(result: Result<StashItem?, Error>, for _: AccountAddress) {
        do {
            extrinisicService = nil
            clear(streamableProvider: &balanceProvider)
            clear(dataProvider: &ledgerProvider)

            let maybeStashItem = try result.get()
            controllerFee.controllerId = try maybeStashItem.map { try $0.controller.toAccountId() }

            presenter?.didReceiveStashItem(result: result)

            if let stashItem = maybeStashItem {
                provideUnstakingVariant(for: stashItem.stash)
            }

            guard let controllerId else {
                presenter?.didReceiveStakingLedger(result: .success(nil))
                presenter?.didReceiveAccountBalance(result: .success(nil))
                return
            }

            ledgerProvider = subscribeLedgerInfo(
                for: controllerId,
                chainId: chainAsset.chain.chainId
            )

            balanceProvider = subscribeToAssetBalanceProvider(
                for: controllerId,
                chainId: chainAsset.chain.chainId,
                assetId: chainAsset.asset.assetId
            )

            fetchFirstMetaAccountResponse(
                for: controllerId,
                accountRequest: chainAsset.chain.accountRequest(),
                repositoryFactory: accountRepositoryFactory,
                operationQueue: operationQueue
            ) { [weak self] result in
                guard self?.controllerId == controllerId else {
                    return
                }

                if case let .success(maybeController) = result, let controller = maybeController {
                    self?.handleControllerMetaAccount(response: controller)
                }

                switch result {
                case let .success(response):
                    let account = response?.chainAccount
                    self?.presenter?.didReceiveController(result: .success(account))
                case let .failure(error):
                    self?.presenter?.didReceiveController(result: .failure(error))
                }
            }

        } catch {
            controllerFee.controllerId = nil
            presenter?.didReceiveStashItem(result: .failure(error))
            presenter?.didReceiveAccountBalance(result: .failure(error))
            presenter?.didReceiveStakingLedger(result: .failure(error))
        }
    }

    func handleLedgerInfo(
        result: Result<Staking.Ledger?, Error>,
        accountId _: AccountId,
        chainId _: ChainModel.Id
    ) {
        presenter?.didReceiveStakingLedger(result: result)
    }
}

extension StakingUnbondSetupInteractor: PriceLocalStorageSubscriber, PriceLocalSubscriptionHandler {
    func handlePrice(result: Result<PriceData?, Error>, priceId _: AssetModel.PriceId) {
        presenter?.didReceivePriceData(result: result)
    }
}

extension StakingUnbondSetupInteractor: WalletLocalStorageSubscriber, WalletLocalSubscriptionHandler {
    func handleAssetBalance(
        result: Result<AssetBalance?, Error>,
        accountId: AccountId,
        chainId _: ChainModel.Id,
        assetId _: AssetModel.Id
    ) {
        guard controllerFee.receiveBalance(result, for: accountId) else {
            return
        }

        presenter?.didReceiveAccountBalance(result: result)
    }
}

extension StakingUnbondSetupInteractor: ExtrinsicFeeProxyDelegate {
    func didReceiveFee(result: Result<ExtrinsicFeeProtocol, Error>, for identifier: TransactionFeeId) {
        guard identifier == controllerId?.toHex() else {
            return
        }

        controllerFee.feeOrigin = (try? result.get())?.originAccountId
        presenter?.didReceiveFee(result: result)
    }
}

extension StakingUnbondSetupInteractor: SelectedCurrencyDepending {
    func applyCurrency() {
        guard presenter != nil,
              let priceId = chainAsset.asset.priceId else {
            return
        }

        priceProvider = subscribeToPrice(for: priceId, currency: selectedCurrency)
    }
}
