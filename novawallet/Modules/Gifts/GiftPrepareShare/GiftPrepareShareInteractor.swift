import Foundation
import BigInt
import Operation_iOS

final class GiftPrepareShareInteractor {
    weak var presenter: GiftPrepareShareInteractorOutputProtocol?

    let giftId: GiftModel.Id
    let selectedWallet: MetaAccountModel
    let reclaimWrapperFactory: GiftReclaimWrapperFactoryProtocol
    let giftSecretsManager: GiftSecretsProvidingProtocol
    let giftRepository: AnyDataProviderRepository<GiftModel>
    let chainRegistry: ChainRegistryProtocol
    let operationQueue: OperationQueue

    let logger: LoggerProtocol

    private let quoteCall = CancellableCallStore()

    init(
        selectedWallet: MetaAccountModel,
        giftRepository: AnyDataProviderRepository<GiftModel>,
        reclaimWrapperFactory: GiftReclaimWrapperFactoryProtocol,
        giftSecretsManager: GiftSecretsManagerProtocol,
        chainRegistry: ChainRegistryProtocol,
        giftId: GiftModel.Id,
        operationQueue: OperationQueue,
        logger: LoggerProtocol
    ) {
        self.selectedWallet = selectedWallet
        self.giftRepository = giftRepository
        self.reclaimWrapperFactory = reclaimWrapperFactory
        self.giftSecretsManager = giftSecretsManager
        self.chainRegistry = chainRegistry
        self.giftId = giftId
        self.operationQueue = operationQueue
        self.logger = logger
    }

    deinit {
        quoteCall.clear()
    }
}

// MARK: - Private

private extension GiftPrepareShareInteractor {
    func provideData(for giftId: GiftModel.Id) {
        let fetchOperation = giftRepository.fetchOperation(
            by: { giftId },
            options: .init()
        )

        execute(
            operation: fetchOperation,
            inOperationQueue: operationQueue,
            runningCallbackIn: .main
        ) { [weak self] result in
            guard let self else { return }

            switch result {
            case let .success(gift):
                guard
                    let gift,
                    let chain = chainRegistry.getChain(for: gift.chainAssetId.chainId),
                    let chainAsset = chain.chainAsset(for: gift.chainAssetId.assetId)
                else { return }

                let outputModel = GiftPrepareShareInteractorOutputData(
                    chainAsset: chainAsset,
                    gift: gift
                )

                presenter?.didReceive(outputModel)
            case let .failure(error):
                presenter?.didReceive(error)
                logger.error("Failed on fetch local gift: \(error)")
            }
        }
    }

    func fetchSharingPayload(gift: GiftModel, chainAsset: ChainAsset) {
        let info = GiftSecretKeyInfo(
            accountId: gift.giftAccountId,
            ethereumBased: chainAsset.chain.isEthereumBased
        )
        let operation: BaseOperation<GiftSecrets> = giftSecretsManager.getSecrets(for: info)

        execute(
            operation: operation,
            inOperationQueue: operationQueue,
            backingCallIn: quoteCall,
            runningCallbackIn: .main
        ) { [weak self] result in
            guard let self else { return }

            switch result {
            case let .success(secrets):
                let payload = createSharingPayload(with: secrets, chainAsset: chainAsset)
                presenter?.didReceive(payload)
            case let .failure(error):
                presenter?.didFailShare(error)
            }
        }
    }

    func createSharingPayload(
        with secrets: GiftSecrets,
        chainAsset: ChainAsset
    ) -> GiftSharingPayload {
        let chainId = chainAsset.chainAssetId.chainId.split(by: .colon).last ?? ""

        return GiftSharingPayload(
            seed: secrets.seed.toHexString(),
            chainId: chainId,
            assetSymbol: chainAsset.asset.symbol
        )
    }
}

extension GiftPrepareShareInteractor: GiftPrepareShareInteractorInputProtocol {
    func setup() {
        provideData(for: giftId)
    }

    func share(
        gift: GiftModel,
        chainAsset: ChainAsset
    ) {
        guard !quoteCall.hasCall else { return }

        guard chainAsset.asset.isAnyEvm else {
            fetchSharingPayload(gift: gift, chainAsset: chainAsset)
            return
        }

        let quote = reclaimWrapperFactory.quoteGift(gift, selectedWallet: selectedWallet)
        let local = giftRepository.fetchOperation(by: { gift.identifier }, options: .init())
        let check = ClosureOperation<Void> {
            guard
                try quote.targetOperation.extractNoCancellableResultData().canShare,
                let current = try local.extractNoCancellableResultData(),
                current.status == .pending
            else { throw GiftSpendError.insufficientBalance }
        }

        check.addDependency(local)
        check.addDependency(quote.targetOperation)

        executeCancellable(
            wrapper: quote.insertingHead(operations: [local]).insertingTail(operation: check),
            inOperationQueue: operationQueue,
            backingCallIn: quoteCall,
            runningCallbackIn: .main
        ) { [weak self] result in
            switch result {
            case .success:
                self?.fetchSharingPayload(gift: gift, chainAsset: chainAsset)
            case let .failure(error):
                self?.presenter?.didFailShare(error)
            }
        }
    }

    func reclaim(gift: GiftModel, confirmedAmount: BigUInt?) {
        guard !quoteCall.hasCall else { return }

        guard let confirmedAmount else {
            executeCancellable(
                wrapper: reclaimWrapperFactory.quoteGift(gift, selectedWallet: selectedWallet),
                inOperationQueue: operationQueue,
                backingCallIn: quoteCall,
                runningCallbackIn: .main
            ) { [weak self] result in
                switch result {
                case let .success(quote):
                    self?.presenter?.didReceiveReclaimAmount(quote.reclaimAmount)
                case let .failure(error):
                    self?.presenter?.didReceive(error)
                }
            }

            return
        }

        let wrapper = reclaimWrapperFactory.reclaimGift(
            gift,
            selectedWallet: selectedWallet,
            confirmedAmount: confirmedAmount
        )

        execute(
            wrapper: wrapper,
            inOperationQueue: operationQueue,
            runningCallbackIn: .main
        ) { [weak self] result in
            switch result {
            case .success:
                self?.presenter?.didReceiveClaimSuccess()
            case let .failure(GiftSpendError.amountChanged(amount)):
                self?.presenter?.didReceiveReclaimAmount(amount)
            case let .failure(error):
                self?.presenter?.didReceive(error)
            }
        }
    }
}

struct GiftPrepareShareInteractorOutputData {
    let chainAsset: ChainAsset
    let gift: GiftModel
}

struct GiftSharingPayload {
    let seed: String
    let chainId: ChainModel.Id
    let assetSymbol: AssetModel.Symbol
}
