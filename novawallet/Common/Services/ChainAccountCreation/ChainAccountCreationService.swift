import Foundation
import Operation_iOS
import Keystore_iOS

protocol ChainAccountCreationServiceProtocol {
    func createAccount(
        for walletId: MetaAccountModel.Id,
        chain: ChainModel,
        completion: @escaping (Result<Void, Error>) -> Void
    )
}

enum ChainAccountCreationError: Error {
    case missingWallet
}

final class ChainAccountCreationService {
    let walletCreationRequestFactory: WalletCreationRequestFactoryProtocol
    let walletRepository: AnyDataProviderRepository<ManagedMetaAccountModel>
    let accountOperationFactory: MetaAccountOperationFactoryProtocol
    let settings: SelectedWalletSettings
    let eventCenter: EventCenterProtocol
    let operationQueue: OperationQueue

    private let callStore = CancellableCallStore()

    init(
        walletCreationRequestFactory: WalletCreationRequestFactoryProtocol,
        walletRepository: AnyDataProviderRepository<ManagedMetaAccountModel>,
        accountOperationFactory: MetaAccountOperationFactoryProtocol,
        settings: SelectedWalletSettings,
        eventCenter: EventCenterProtocol,
        operationQueue: OperationQueue
    ) {
        self.walletCreationRequestFactory = walletCreationRequestFactory
        self.walletRepository = walletRepository
        self.accountOperationFactory = accountOperationFactory
        self.settings = settings
        self.eventCenter = eventCenter
        self.operationQueue = operationQueue
    }
}

extension ChainAccountCreationService {
    static func createDefault() -> ChainAccountCreationService {
        let walletRepository = UserDataStorageFacade.shared.createRepository(
            mapper: AnyCoreDataMapper(ManagedMetaAccountMapper())
        )

        return ChainAccountCreationService(
            walletCreationRequestFactory: WalletCreationRequestFactory(),
            walletRepository: AnyDataProviderRepository(walletRepository),
            accountOperationFactory: MetaAccountOperationFactory(keystore: Keychain()),
            settings: SelectedWalletSettings.shared,
            eventCenter: EventCenter.shared,
            operationQueue: OperationManagerFacade.sharedDefaultQueue
        )
    }
}

// MARK: Private

private extension ChainAccountCreationService {
    func createAccountWrapper(
        for walletId: MetaAccountModel.Id,
        chain: ChainModel,
        request: ChainAccountImportMnemonicRequest
    ) -> CompoundOperationWrapper<Void> {
        let walletFetchOperation = walletRepository.fetchOperation(by: walletId, options: RepositoryFetchOptions())

        let accountReplaceWrapper: CompoundOperationWrapper<MetaAccountModel>
        accountReplaceWrapper = OperationCombiningService.compoundNonOptionalWrapper(
            operationManager: OperationManager(operationQueue: operationQueue)
        ) {
            guard let wallet = try walletFetchOperation.extractNoCancellableResultData()?.info else {
                throw ChainAccountCreationError.missingWallet
            }

            let accountCreationOperation = self.accountOperationFactory.replaceChainAccountOperation(
                for: wallet,
                request: request,
                chainId: chain.chainId
            )

            return CompoundOperationWrapper(targetOperation: accountCreationOperation)
        }

        accountReplaceWrapper.addDependency(operations: [walletFetchOperation])

        let saveOperation = walletRepository.saveOperation({
            guard let originalManagedWallet = try walletFetchOperation.extractNoCancellableResultData() else {
                return []
            }

            let changedWallet = try accountReplaceWrapper.targetOperation.extractNoCancellableResultData()

            let changedManagedWallet = originalManagedWallet.replacingInfo(changedWallet)

            return [changedManagedWallet]
        }, {
            []
        })

        saveOperation.addDependency(accountReplaceWrapper.targetOperation)

        return accountReplaceWrapper
            .insertingHead(operations: [walletFetchOperation])
            .insertingTail(operation: saveOperation)
    }

    func notifyAccountCreation(in walletId: MetaAccountModel.Id) {
        if let selectedWallet = settings.value, selectedWallet.identifier == walletId {
            settings.setup()

            eventCenter.notify(with: SelectedWalletSwitched())
        }

        eventCenter.notify(with: ChainAccountChanged())
    }
}

// MARK: ChainAccountCreationServiceProtocol

extension ChainAccountCreationService: ChainAccountCreationServiceProtocol {
    func createAccount(
        for walletId: MetaAccountModel.Id,
        chain: ChainModel,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        guard !callStore.hasCall else {
            return
        }

        do {
            let request = try walletCreationRequestFactory.createAccountRequest(for: chain)

            let wrapper = createAccountWrapper(for: walletId, chain: chain, request: request)

            executeCancellable(
                wrapper: wrapper,
                inOperationQueue: operationQueue,
                backingCallIn: callStore,
                runningCallbackIn: .main
            ) { [weak self] result in
                guard let self else {
                    return
                }

                switch result {
                case .success:
                    notifyAccountCreation(in: walletId)
                    completion(.success(()))
                case let .failure(error):
                    completion(.failure(error))
                }
            }
        } catch {
            completion(.failure(error))
        }
    }
}
