import UIKit
import Operation_iOS
import Keystore_iOS
import NovaCrypto

enum AccountManagementError: Error {
    case missingAccount
}

final class AccountManagementInteractor {
    weak var presenter: AccountManagementInteractorOutputProtocol?

    let cloudBackupSyncService: CloudBackupSyncServiceProtocol
    let walletRepository: AnyDataProviderRepository<ManagedMetaAccountModel>
    let chainRepository: AnyDataProviderRepository<ChainModel>
    let settings: SelectedWalletSettings
    let operationQueue: OperationQueue
    let eventCenter: EventCenterProtocol
    let chainsFilter: AccountManagementFilterProtocol
    let keystore: KeystoreProtocol

    private lazy var saveScheduler = Scheduler(with: self, callbackQueue: .main)
    private var saveInterval: TimeInterval
    private var pendingName: String?
    private var pendingWalletId: String?

    init(
        cloudBackupSyncService: CloudBackupSyncServiceProtocol,
        walletRepository: AnyDataProviderRepository<ManagedMetaAccountModel>,
        chainRepository: AnyDataProviderRepository<ChainModel>,
        operationQueue: OperationQueue,
        settings: SelectedWalletSettings,
        eventCenter: EventCenterProtocol,
        keystore: KeystoreProtocol,
        chainsFilter: AccountManagementFilterProtocol,
        saveInterval: TimeInterval = 2.0
    ) {
        self.cloudBackupSyncService = cloudBackupSyncService
        self.walletRepository = walletRepository
        self.chainRepository = chainRepository
        self.operationQueue = operationQueue
        self.settings = settings
        self.eventCenter = eventCenter
        self.keystore = keystore
        self.chainsFilter = chainsFilter
        self.saveInterval = saveInterval
    }

    // MARK: - Fetching functions

    private func filterChainsAndNotify(for chains: [ChainModel], wallet: MetaAccountModel) {
        let filteredChains = chains.filter { chainsFilter.accountManagementSupports(wallet: wallet, for: $0) }
        presenter?.didReceiveChains(.success(filteredChains.reduceToDict()))
    }

    private func fetchChains(for wallet: MetaAccountModel) {
        let operation = chainRepository.fetchAllOperation(with: RepositoryFetchOptions())

        execute(
            operation: operation,
            inOperationQueue: operationQueue,
            runningCallbackIn: .main
        ) { [weak self] result in
            switch result {
            case let .success(chains):
                self?.filterChainsAndNotify(for: chains, wallet: wallet)
            case let .failure(error):
                self?.presenter?.didReceiveChains(.failure(error))
            }
        }
    }

    private func fetchWalletAndChains(with walletId: String) {
        let operation = walletRepository.fetchOperation(
            by: walletId,
            options: RepositoryFetchOptions()
        )

        execute(
            operation: operation,
            inOperationQueue: operationQueue,
            runningCallbackIn: .main
        ) { [weak self] result in
            switch result {
            case let .success(optManagedWallet):
                let optWallet = optManagedWallet?.info

                if let wallet = optWallet {
                    self?.fetchChains(for: wallet)
                    self?.fetchDelegateWalletIfneeded(for: wallet)
                } else {
                    self?.presenter?.didReceiveChains(.success([:]))
                }

                self?.presenter?.didReceiveWallet(.success(optWallet))
            case let .failure(error):
                self?.presenter?.didReceiveWallet(.failure(error))
                self?.presenter?.didReceiveChains(.failure(error))
            }
        }
    }

    func fetchDelegateWalletIfneeded(for wallet: MetaAccountModel) {
        guard let delegationId = wallet.getDelegateIdentifier() else { return }

        let operation = walletRepository.fetchAllOperation(with: RepositoryFetchOptions())

        execute(
            operation: operation,
            inOperationQueue: operationQueue,
            runningCallbackIn: .main
        ) { [weak self] result in
            switch result {
            case let .success(wallets):
                let delegateWallet = if let chainId = delegationId.chainId {
                    wallets.first(where: { $0.info.has(
                        accountId: delegationId.delegateAccountId,
                        chainId: chainId
                    ) })?.info
                } else {
                    wallets.first(where: { $0.info.contains(
                        accountId: delegationId.delegateAccountId
                    ) })?.info
                }
                self?.presenter?.didReceiveDelegateWallet(.success(delegateWallet))
            case let .failure(error):
                self?.presenter?.didReceiveDelegateWallet(.failure(error))
            }
        }
    }

    // MARK: - Result handling functions

    private func handleNameSaveOperationResult(
        result: Result<Void, Error>?,
        newName: String,
        walletId: String
    ) {
        guard let result = result else {
            presenter?.didSaveWalletName(.failure(BaseOperationError.parentOperationCancelled))
            return
        }

        switch result {
        case .success:
            if let selectedWallet = settings.value,
               selectedWallet.identifier == walletId {
                settings.setup()
                eventCenter.notify(with: WalletNameChanged(isSelectedWallet: true))
            } else {
                eventCenter.notify(with: WalletNameChanged(isSelectedWallet: false))
            }

            presenter?.didSaveWalletName(.success(newName))

        case let .failure(error):
            presenter?.didSaveWalletName(.failure(error))
        }
    }

    // MARK: - Actions

    private func performWalletNameSave(newName: String, for walletId: String) {
        let fetchOperation = walletRepository.fetchOperation(
            by: walletId, options: RepositoryFetchOptions()
        )

        let saveOperation = walletRepository.saveOperation({
            guard let currentItem = try fetchOperation.extractNoCancellableResultData()
            else {
                throw AccountManagementError.missingAccount
            }

            guard currentItem.info.name != newName else {
                return []
            }

            let newInfo = currentItem.info.replacingName(with: newName)
            let changedItem = currentItem.replacingInfo(newInfo)

            return [changedItem]
        }, { [] })

        saveOperation.addDependency(fetchOperation)

        let wrapper = CompoundOperationWrapper(targetOperation: saveOperation, dependencies: [fetchOperation])

        execute(
            wrapper: wrapper,
            inOperationQueue: operationQueue,
            runningCallbackIn: .main
        ) { [weak self] _ in
            self?.handleNameSaveOperationResult(
                result: saveOperation.result,
                newName: newName,
                walletId: walletId
            )
        }
    }

    private func performChangeFinalizationIfNeeded() {
        guard let name = pendingName, let walletId = pendingWalletId else { return }

        pendingName = nil
        pendingWalletId = nil

        performWalletNameSave(newName: name, for: walletId)
    }

    private func subscribeCloudBackupState() {
        cloudBackupSyncService.subscribeState(
            self,
            notifyingIn: .main
        ) { [weak self] state in
            self?.presenter?.didReceiveCloudBackup(state: state)
        }
    }
}

// MARK: - AccountManagementInteractorInputProtocol

extension AccountManagementInteractor: AccountManagementInteractorInputProtocol {
    func setup(walletId: String) {
        subscribeCloudBackupState()
        fetchWalletAndChains(with: walletId)
    }

    func save(name: String, walletId: String) {
        let shouldScheduleSave = pendingName == nil

        pendingName = name
        pendingWalletId = walletId

        if shouldScheduleSave {
            saveScheduler.notifyAfter(saveInterval)
        }
    }

    func flushPendingName() {
        performChangeFinalizationIfNeeded()
    }

    func requestExportOptions(metaAccount: MetaAccountModel, chain: ChainModel) {
        do {
            guard let accountResponse = metaAccount.fetch(for: chain.accountRequest()) else {
                throw ChainAccountFetchingError.accountNotExists
            }

            let accountId = metaAccount.fetchChainAccountId(for: chain.accountRequest())

            var options: [SecretSource] = []

            let entropyTag = KeystoreTagV2.entropyTagForMetaId(
                metaAccount.metaId,
                accountId: accountId
            )
            if try keystore.checkKey(for: entropyTag) {
                options.append(.mnemonic(.appDefault))
            }

            // use private key for ethereum and seed for substrate
            let seedTag = chain.isEthereumBased ?
                KeystoreTagV2.ethereumSecretKeyTagForMetaId(metaAccount.metaId, accountId: accountId) :
                KeystoreTagV2.substrateSeedTagForMetaId(metaAccount.metaId, accountId: accountId)
            let hasSeed = try keystore.checkKey(for: seedTag)
            if hasSeed || accountResponse.cryptoType.supportsSeedFromSecretKey {
                options.append(.seed)
            }

            options.append(.keystore)

            presenter?.didReceive(
                exportOptionsResult: .success(options),
                metaAccount: metaAccount,
                chain: chain
            )
        } catch {
            presenter?.didReceive(
                exportOptionsResult: .failure(error),
                metaAccount: metaAccount,
                chain: chain
            )
        }
    }

    func reload(walletId: String) {
        fetchWalletAndChains(with: walletId)
    }
}

// MARK: - SchedulerDelegate

extension AccountManagementInteractor: SchedulerDelegate {
    func didTrigger(scheduler _: SchedulerProtocol) {
        performChangeFinalizationIfNeeded()
    }
}
