import Foundation
import Operation_iOS

enum ExchangerDepositHostFactoryError: Error {
    case unsupportedAsset
    case noAccount
    case connectionUnavailable
    case unsupportedLocalSigner
}

struct ExchangerDepositHostFactory {
    let wallet: MetaAccountModel
    let chainRegistry: ChainRegistryProtocol
    let signingWrapperFactory: SigningWrapperFactoryProtocol
    let feeEstimatingFactory: ExtrinsicCustomFeeEstimatingFactoryProtocol
    let userStorageFacade: StorageFacadeProtocol
    let substrateStorageFacade: StorageFacadeProtocol
    let trackingFacade: TransactionTrackingFacadeProtocol
    let operationQueue: OperationQueue
    let logger: LoggerProtocol
}

extension ExchangerDepositHostFactory {
    static func depositSigner(
        _ signer: SigningWrapperProtocol,
        for accountType: MetaAccountModelType
    ) throws -> SigningWrapperProtocol {
        guard accountType == .secrets else {
            return signer
        }

        guard let local = signer as? SigningWrapper else {
            throw ExchangerDepositHostFactoryError.unsupportedLocalSigner
        }

        return ExchangerDepositSigner(local)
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
            signingWrapper: try Self.depositSigner(
                signingWrapperFactory.createSigningWrapper(for: wallet.metaId, accountResponse: account),
                for: account.type
            ),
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
            gasLimitProvider: EvmDefaultGasLimitProvider(operationFactory: operationFactory),
            nonceProvider: EvmDefaultNonceProvider(operationFactory: operationFactory),
            chain: chain,
            operationQueue: operationQueue,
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
            signingWrapper: try Self.depositSigner(
                signingWrapperFactory.createSigningWrapper(for: ethereumAccount),
                for: ethereumAccount.type
            ),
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
