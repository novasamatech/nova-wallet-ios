import UIKit
import Operation_iOS
import BigInt

class GiftClaimInteractor {
    weak var presenter: GiftClaimInteractorOutputProtocol?

    let chainRegistry: ChainRegistryProtocol
    let walletOperationFactory: GiftClaimWalletOperationFactoryProtocol
    let walletListLocalSubscriptionFactory: WalletListLocalSubscriptionFactoryProtocol
    let logger: LoggerProtocol

    let claimableGift: ClaimGiftPayload
    let totalAmount: BigUInt

    var walletListSubscription: StreamableProvider<ManagedMetaAccountModel>?
    let setupCall = CancellableCallStore()

    let operationQueue: OperationQueue

    init(
        chainRegistry: ChainRegistryProtocol,
        claimableGift: ClaimGiftPayload,
        walletOperationFactory: GiftClaimWalletOperationFactoryProtocol,
        walletListLocalSubscriptionFactory: WalletListLocalSubscriptionFactoryProtocol,
        logger: LoggerProtocol,
        totalAmount: BigUInt,
        operationQueue: OperationQueue
    ) {
        self.chainRegistry = chainRegistry
        self.walletOperationFactory = walletOperationFactory
        self.walletListLocalSubscriptionFactory = walletListLocalSubscriptionFactory
        self.logger = logger
        self.claimableGift = claimableGift
        self.totalAmount = totalAmount
        self.operationQueue = operationQueue
    }

    deinit {
        setupCall.clear()
    }

    func performSetup(with _: MetaAccountModel?) {
        fatalError("Must be overriden by a subclass")
    }

    func claimGift(giftDescription _: ClaimableGiftDescription) {
        fatalError("Must be overriden by a subclass")
    }
}

extension GiftClaimInteractor: GiftClaimInteractorInputProtocol {
    func setup() {
        walletListSubscription = subscribeSelectedWalletProvider()

        if walletListSubscription == nil {
            performSetup(with: nil)
        }
    }

    func claimGift(with giftDescription: ClaimableGiftDescription) {
        claimGift(giftDescription: giftDescription)
    }

    func changeWallet(to wallet: MetaAccountModel?) {
        setupCall.clear()
        performSetup(with: wallet)
    }
}

extension GiftClaimInteractor: WalletListLocalStorageSubscriber, WalletListLocalSubscriptionHandler {
    func handleSelectedWallet(result: Result<ManagedMetaAccountModel?, any Error>) {
        switch result {
        case let .success(managedMetaAccount):
            presenter?.didReceive(selectedWallet: managedMetaAccount?.info)
        case let .failure(error):
            presenter?.didReceive(selectedWallet: nil)
            logger.error("Failed on wallet subscription: \(error)")
        }
    }
}

extension GiftClaimInteractor {
    struct ClaimSetupResult {
        let giftedWallet: GiftedWalletType
        let giftDescription: ClaimableGiftDescription
    }
}
