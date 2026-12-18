import Keystore_iOS
import Operation_iOS
import NovaCrypto

final class StakingRewardDestSetupInteractor: AccountFetching {
    weak var presenter: StakingRewardDestSetupInteractorOutputProtocol?

    let selectedAccount: ChainAccountResponse
    let chainAsset: ChainAsset
    let stakingLocalSubscriptionFactory: StakingLocalSubscriptionFactoryProtocol
    let walletLocalSubscriptionFactory: WalletLocalSubscriptionFactoryProtocol
    let priceLocalSubscriptionFactory: PriceProviderFactoryProtocol
    let extrinsicServiceFactory: ExtrinsicServiceFactoryProtocol
    let calculatorService: RewardCalculatorServiceProtocol
    let runtimeService: RuntimeCodingServiceProtocol
    let operationQueue: OperationQueue
    let accountRepositoryFactory: AccountRepositoryFactoryProtocol
    let feeProxy: ExtrinsicFeeProxyProtocol

    private(set) var controllerFee = StakingControllerFeeState()

    private var stashItemProvider: StreamableProvider<StashItem>?
    private var priceProvider: StreamableProvider<PriceData>?
    private var balanceProvider: StreamableProvider<AssetBalance>?
    private var payeeProvider: AnyDataProvider<DecodedPayee>?
    private var ledgerProvider: AnyDataProvider<DecodedLedgerInfo>?
    private var nominationProvider: AnyDataProvider<DecodedNomination>?

    private var stashItem: StashItem?

    private var extrinsicService: ExtrinsicServiceProtocol?

    private lazy var callFactory = SubstrateCallFactory()

    init(
        selectedAccount: ChainAccountResponse,
        chainAsset: ChainAsset,
        stakingLocalSubscriptionFactory: StakingLocalSubscriptionFactoryProtocol,
        walletLocalSubscriptionFactory: WalletLocalSubscriptionFactoryProtocol,
        priceLocalSubscriptionFactory: PriceProviderFactoryProtocol,
        extrinsicServiceFactory: ExtrinsicServiceFactoryProtocol,
        calculatorService: RewardCalculatorServiceProtocol,
        runtimeService: RuntimeCodingServiceProtocol,
        operationQueue: OperationQueue,
        accountRepositoryFactory: AccountRepositoryFactoryProtocol,
        feeProxy: ExtrinsicFeeProxyProtocol,
        currencyManager: CurrencyManagerProtocol
    ) {
        self.selectedAccount = selectedAccount
        self.chainAsset = chainAsset
        self.stakingLocalSubscriptionFactory = stakingLocalSubscriptionFactory
        self.walletLocalSubscriptionFactory = walletLocalSubscriptionFactory
        self.priceLocalSubscriptionFactory = priceLocalSubscriptionFactory
        self.extrinsicServiceFactory = extrinsicServiceFactory
        self.calculatorService = calculatorService
        self.runtimeService = runtimeService
        self.operationQueue = operationQueue
        self.accountRepositoryFactory = accountRepositoryFactory
        self.feeProxy = feeProxy
        self.currencyManager = currencyManager
    }

    private func setupExtrinsicServiceIfNeeded(response: MetaChainAccountResponse) {
        guard extrinsicService == nil else {
            return
        }

        let chain = chainAsset.chain

        extrinsicService = extrinsicServiceFactory.createService(
            account: response.chainAccount,
            chain: chain
        )

        estimateFee()
    }

    private func provideRewardCalculator() {
        let operation = calculatorService.fetchCalculatorOperation()

        execute(
            operation: operation,
            inOperationQueue: operationQueue,
            runningCallbackIn: .main
        ) { [weak self] result in
            switch result {
            case let .success(calculator):
                self?.presenter?.didReceiveCalculator(result: .success(calculator))
            case let .failure(error):
                self?.presenter?.didReceiveCalculator(result: .failure(error))
            }
        }
    }

    private func handleStashItemAccounts(for stashId: AccountId, controllerId: AccountId) {
        fetchFirstMetaAccountResponse(
            for: controllerId,
            accountRequest: chainAsset.chain.accountRequest(),
            repositoryFactory: accountRepositoryFactory,
            operationQueue: operationQueue
        ) { [weak self] result in
            switch result {
            case let .success(accountResponse):
                if let accountResponse = accountResponse {
                    self?.setupExtrinsicServiceIfNeeded(response: accountResponse)
                }

                self?.presenter?.didReceiveController(result: .success(accountResponse))
            case let .failure(error):
                self?.presenter?.didReceiveController(result: .failure(error))
            }
        }

        fetchFirstMetaAccountResponse(
            for: stashId,
            accountRequest: chainAsset.chain.accountRequest(),
            repositoryFactory: accountRepositoryFactory,
            operationQueue: operationQueue
        ) { [weak self] result in
            switch result {
            case let .success(accountResponse):
                if let accountResponse = accountResponse {
                    self?.setupExtrinsicServiceIfNeeded(response: accountResponse)
                }

                self?.presenter?.didReceiveStash(result: .success(accountResponse))
            case let .failure(error):
                self?.presenter?.didReceiveStash(result: .failure(error))
            }
        }
    }
}

extension StakingRewardDestSetupInteractor: StakingRewardDestSetupInteractorInputProtocol {
    func setup() {
        if let address = try? selectedAccount.accountId.toAddress(using: chainAsset.chain.chainFormat) {
            stashItemProvider = subscribeStashItemProvider(for: address, chainId: chainAsset.chain.chainId)
        } else {
            presenter?.didReceiveStashItem(result: .failure(CommonError.undefined))
        }

        if let priceId = chainAsset.asset.priceId {
            priceProvider = subscribeToPrice(for: priceId, currency: selectedCurrency)
        } else {
            presenter?.didReceivePriceData(result: .success(nil))
        }

        provideRewardCalculator()

        feeProxy.delegate = self
    }

    func estimateFee() {
        guard let extrinsicService = extrinsicService else {
            controllerFee.feeOrigin = nil
            presenter?.didReceiveFee(result: .failure(CommonError.undefined))
            return
        }

        let setPayeeCall = callFactory.setPayee(for: .account(selectedAccount.accountId))

        feeProxy.estimateFee(
            using: extrinsicService,
            reuseIdentifier: setPayeeCall.callName
        ) { builder in
            try builder.adding(call: setPayeeCall)
        }
    }

    func fetchPayoutAccounts() {
        let repository = accountRepositoryFactory.createMetaAccountRepository(
            for: nil,
            sortDescriptors: [NSSortDescriptor.accountsByOrder]
        )

        fetchAllMetaAccountResponses(
            for: chainAsset.chain.accountRequest(),
            repository: repository,
            operationQueue: operationQueue
        ) { [weak self] result in
            switch result {
            case let .success(responses):
                self?.presenter?.didReceiveAccounts(result: .success(responses))
            case let .failure(error):
                self?.presenter?.didReceiveAccounts(result: .failure(error))
            }
        }
    }
}

extension StakingRewardDestSetupInteractor: StakingLocalStorageSubscriber,
    StakingLocalSubscriptionHandler, AnyProviderAutoCleaning {
    func handleStashItem(result: Result<StashItem?, Error>, for _: AccountAddress) {
        do {
            clear(dataProvider: &ledgerProvider)
            clear(dataProvider: &payeeProvider)
            clear(streamableProvider: &balanceProvider)
            clear(dataProvider: &nominationProvider)

            stashItem = try result.get()

            let maybeStashId = try stashItem.map { try $0.stash.toAccountId() }
            controllerFee.controllerId = try stashItem.map { try $0.controller.toAccountId() }

            presenter?.didReceiveStashItem(result: result)

            if let stashId = maybeStashId, let controllerId = controllerFee.controllerId {
                ledgerProvider = subscribeLedgerInfo(
                    for: controllerId,
                    chainId: chainAsset.chain.chainId
                )

                payeeProvider = subscribePayee(
                    for: stashId,
                    chainId: chainAsset.chain.chainId
                )

                nominationProvider = subscribeNomination(
                    for: stashId,
                    chainId: chainAsset.chain.chainId
                )

                balanceProvider = subscribeToAssetBalanceProvider(
                    for: controllerId,
                    chainId: chainAsset.chain.chainId,
                    assetId: chainAsset.asset.assetId
                )

                handleStashItemAccounts(for: stashId, controllerId: controllerId)

            } else {
                presenter?.didReceiveStakingLedger(result: .success(nil))
                presenter?.didReceiveAccountBalance(result: .success(nil))
                presenter?.didReceiveRewardDestinationAccount(result: .success(nil))
                presenter?.didReceiveNomination(result: .success(nil))
                presenter?.didReceiveController(result: .success(nil))
            }

        } catch {
            controllerFee.controllerId = nil
            presenter?.didReceiveStashItem(result: .failure(error))
            presenter?.didReceiveController(result: .failure(error))
            presenter?.didReceiveStakingLedger(result: .failure(error))
            presenter?.didReceiveAccountBalance(result: .failure(error))
            presenter?.didReceiveRewardDestinationAccount(result: .failure(error))
            presenter?.didReceiveNomination(result: .failure(error))
        }
    }

    func handleLedgerInfo(
        result: Result<Staking.Ledger?, Error>,
        accountId _: AccountId,
        chainId _: ChainModel.Id
    ) {
        presenter?.didReceiveStakingLedger(result: result)
    }

    func handleNomination(
        result: Result<Staking.Nomination?, Error>,
        accountId _: AccountId,
        chainId _: ChainModel.Id
    ) {
        presenter?.didReceiveNomination(result: result)
    }

    func handlePayee(
        result: Result<Staking.RewardDestinationArg?, Error>,
        accountId: AccountId,
        chainId _: ChainModel.Id
    ) {
        do {
            guard let payee = try result.get(), let stashItem = stashItem else {
                presenter?.didReceiveRewardDestinationAccount(result: .failure(CommonError.undefined))
                return
            }

            let rewardDestination = try RewardDestination(
                payee: payee,
                stashItem: stashItem,
                chainFormat: chainAsset.chain.chainFormat
            )

            switch rewardDestination {
            case .restake:
                presenter?.didReceiveRewardDestinationAccount(result: .success(.restake))
            case let .payout(account):
                let accountId = try account.toAccountId()
                fetchFirstMetaAccountResponse(
                    for: accountId,
                    accountRequest: chainAsset.chain.accountRequest(),
                    repositoryFactory: accountRepositoryFactory,
                    operationQueue: operationQueue
                ) { [weak self] result in
                    switch result {
                    case let .success(accountItem):
                        if let accountItem = accountItem {
                            self?.presenter?.didReceiveRewardDestinationAccount(
                                result: .success(.payout(account: accountItem))
                            )
                        } else {
                            self?.presenter?.didReceiveRewardDestinationAddress(
                                result: .success(.payout(account: account))
                            )
                        }
                    case let .failure(error):
                        self?.presenter?.didReceiveRewardDestinationAccount(result: .failure(error))
                    }
                }
            }
        } catch {
            presenter?.didReceiveRewardDestinationAccount(result: .failure(error))
        }
    }
}

extension StakingRewardDestSetupInteractor: WalletLocalStorageSubscriber,
    WalletLocalSubscriptionHandler {
    func handleAssetBalance(
        result: Result<AssetBalance?, Error>,
        accountId: AccountId, chainId _: ChainModel.Id,
        assetId _: AssetModel.Id
    ) {
        guard controllerFee.receiveBalance(result, for: accountId) else {
            return
        }

        presenter?.didReceiveAccountBalance(result: result)
    }
}

extension StakingRewardDestSetupInteractor: PriceLocalStorageSubscriber, PriceLocalSubscriptionHandler {
    func handlePrice(result: Result<PriceData?, Error>, priceId _: AssetModel.PriceId) {
        presenter?.didReceivePriceData(result: result)
    }
}

extension StakingRewardDestSetupInteractor: ExtrinsicFeeProxyDelegate {
    func didReceiveFee(result: Result<ExtrinsicFeeProtocol, Error>, for _: TransactionFeeId) {
        controllerFee.feeOrigin = (try? result.get())?.originAccountId
        presenter?.didReceiveFee(result: result)
    }
}

extension StakingRewardDestSetupInteractor: SelectedCurrencyDepending {
    func applyCurrency() {
        guard presenter != nil,
              let priceId = chainAsset.asset.priceId else {
            return
        }

        priceProvider = subscribeToPrice(for: priceId, currency: selectedCurrency)
    }
}
