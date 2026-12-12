import Foundation
import Operation_iOS

enum ExchangerDepositHostFactoryError: Error {
    case unsupportedAsset
    case noAccount
    case connectionUnavailable
}

final class ExchangerDepositHostFactory {
    let wallet: MetaAccountModel
    let chainRegistry: ChainRegistryProtocol
    let signingWrapperFactory: SigningWrapperFactoryProtocol
    let feeEstimatingFactory: ExtrinsicCustomFeeEstimatingFactoryProtocol
    let userStorageFacade: StorageFacadeProtocol
    let substrateStorageFacade: StorageFacadeProtocol
    let trackingFacade: TransactionTrackingFacadeProtocol
    let operationQueue: OperationQueue
    let logger: LoggerProtocol

    init(
        wallet: MetaAccountModel,
        chainRegistry: ChainRegistryProtocol,
        signingWrapperFactory: SigningWrapperFactoryProtocol,
        feeEstimatingFactory: ExtrinsicCustomFeeEstimatingFactoryProtocol,
        userStorageFacade: StorageFacadeProtocol,
        substrateStorageFacade: StorageFacadeProtocol,
        trackingFacade: TransactionTrackingFacadeProtocol,
        operationQueue: OperationQueue,
        logger: LoggerProtocol
    ) {
        self.wallet = wallet
        self.chainRegistry = chainRegistry
        self.signingWrapperFactory = signingWrapperFactory
        self.feeEstimatingFactory = feeEstimatingFactory
        self.userStorageFacade = userStorageFacade
        self.substrateStorageFacade = substrateStorageFacade
        self.trackingFacade = trackingFacade
        self.operationQueue = operationQueue
        self.logger = logger
    }
}

private extension ExchangerDepositHostFactory {
    func createSubstrateHost(for chain: ChainModel, account: ChainAccountResponse) throws -> ExchangerDepositHosting {
        guard
            let runtimeService = chainRegistry.getRuntimeProvider(for: chain.chainId),
            let connection = chainRegistry.getConnection(for: chain.chainId) else {
            throw ExchangerDepositHostFactoryError.connectionUnavailable
        }

        let serviceFactory = ExtrinsicServiceFactory(
            runtimeRegistry: runtimeService,
            engine: connection,
            operationQueue: operationQueue,
            userStorageFacade: userStorageFacade,
            substrateStorageFacade: substrateStorageFacade,
            logger: logger
        )

        let extrinsicService = serviceFactory.createService(
            account: account,
            chain: chain,
            customFeeEstimatingFactory: feeEstimatingFactory
        )

        return ExchangerSubstrateDepositHost(
            senderAccount: account,
            extrinsicOperationFactory: serviceFactory.createOperationFactory(
                account: account,
                chain: chain,
                customFeeEstimatingFactory: feeEstimatingFactory
            ),
            submissionMonitorFactory: serviceFactory.createExtrinsicSubmissionMonitor(with: extrinsicService),
            signingWrapper: signingWrapperFactory.createSigningWrapper(for: wallet.metaId, accountResponse: account),
            runtimeService: runtimeService,
            assetStorageInfoFactory: AssetStorageInfoOperationFactory(
                chainRegistry: chainRegistry,
                operationQueue: operationQueue
            ),
            operationQueue: operationQueue
        )
    }

    func createEvmHost(for chainAsset: ChainAsset, account: ChainAccountResponse) throws -> ExchangerDepositHosting {
        let chain = chainAsset.chain

        guard
            let ethereumAccount = wallet.fetchEthereum(for: account.accountId),
            let connection = chainRegistry.getConnection(for: chain.chainId) else {
            throw ExchangerDepositHostFactoryError.connectionUnavailable
        }

        let operationFactory = EvmWebSocketOperationFactory(connection: connection)

        let transactionService = EvmTransactionService(
            accountId: account.accountId,
            operationFactory: operationFactory,
            maxPriorityGasPriceProvider: EvmMaxPriorityGasPriceProvider(operationFactory: operationFactory),
            defaultGasPriceProvider: EvmLegacyGasPriceProvider(operationFactory: operationFactory),
            gasLimitProvider: EvmGasLimitProviderFactory.createGasLimitProvider(
                for: chainAsset.asset,
                operationFactory: operationFactory,
                operationQueue: operationQueue,
                logger: logger
            ),
            nonceProvider: EvmDefaultNonceProvider(operationFactory: operationFactory),
            chain: chain,
            operationQueue: operationQueue,
            trustsNodeAnswers: false,
            logger: logger
        )

        let trackedSubmissionFactory = EvmTrackedSubmissionFactory(
            chain: chain,
            submissionService: transactionService,
            trackingFacade: trackingFacade,
            historyRepository: SubstrateRepositoryFactory(storageFacade: substrateStorageFacade).createTxRepository(),
            operationQueue: operationQueue,
            logger: logger
        )

        return ExchangerEvmDepositHost(
            senderAccount: account,
            chain: chain,
            transactionService: transactionService,
            trackedSubmissionFactory: trackedSubmissionFactory,
            trackingFacade: trackingFacade,
            signingWrapper: signingWrapperFactory.createSigningWrapper(for: ethereumAccount),
            persistenceFilter: AccountTypeExtrinsicPersistenceFilter(),
            operationQueue: operationQueue
        )
    }
}

extension ExchangerDepositHostFactory: ExchangerDepositHostFactoryProtocol {
    func createHost(for chainAsset: ChainAsset) throws -> ExchangerDepositHosting {
        guard ExchangerDepositCapability.canDeposit(chainAsset) else {
            throw ExchangerDepositHostFactoryError.unsupportedAsset
        }

        let chain = chainAsset.chain

        guard let account = wallet.fetch(for: chain.accountRequest()) else {
            throw ExchangerDepositHostFactoryError.noAccount
        }

        return chain.isPureEvm
            ? try createEvmHost(for: chainAsset, account: account)
            : try createSubstrateHost(for: chain, account: account)
    }
}
