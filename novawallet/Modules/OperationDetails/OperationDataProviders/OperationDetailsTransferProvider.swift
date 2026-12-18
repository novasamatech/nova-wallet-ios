import Foundation
import BigInt
import Operation_iOS

final class OperationDetailsTransferProvider: OperationDetailsBaseProvider, AccountFetching, AnyCancellableCleaning {
    let walletRepository: AnyDataProviderRepository<MetaAccountModel>
    let operationQueue: OperationQueue

    private var addressCall: CancellableCall?

    init(
        selectedAccount: MetaChainAccountResponse,
        chainAsset: ChainAsset,
        transaction: TransactionHistoryItem,
        walletRepository: AnyDataProviderRepository<MetaAccountModel>,
        operationQueue: OperationQueue
    ) {
        self.walletRepository = walletRepository
        self.operationQueue = operationQueue

        super.init(
            selectedAccount: selectedAccount,
            chainAsset: chainAsset,
            transaction: transaction
        )
    }

    deinit {
        clear(cancellable: &addressCall)
    }
}

private extension OperationDetailsTransferProvider {
    func fetchPeerAddress(for accountAddress: AccountAddress, completion: @escaping (DisplayAddress?) -> Void) {
        let peerAddress = (transaction.sender == accountAddress ? transaction.receiver : transaction.sender)
            ?? transaction.sender
        let accountId = try? peerAddress.toAccountId(using: chain.chainFormat)
        let peerId = accountId?.toHex() ?? peerAddress

        guard let peerId = try? Data(hexString: peerId) else {
            completion(nil)
            return
        }

        weak var call: CancellableCall?
        addressCall = fetchDisplayAddress(
            for: [peerId],
            chain: chain,
            repository: walletRepository,
            operationQueue: operationQueue
        ) { [weak self] result in
            guard let self, let call, self.addressCall === call else {
                return
            }

            self.addressCall = nil

            switch result {
            case let .success(addresses):
                completion(addresses.first)
            case .failure:
                completion(nil)
            }
        }

        call = addressCall
    }
}

extension OperationDetailsTransferProvider: OperationDetailsTransactionUpdating {
    func apply(transaction update: TransactionHistoryItem) -> Bool {
        // A late draft can replace another transfer under the same history identifier.
        guard
            let accountAddress,
            update.identifier == transaction.identifier,
            update.sender == accountAddress || update.receiver == accountAddress else {
            return false
        }

        let type = update.type(for: accountAddress, chainAssetId: chainAsset.chainAssetId)
        guard type == .outgoing || type == .incoming else {
            return false
        }

        transaction = update
        return true
    }
}

extension OperationDetailsTransferProvider: OperationDetailsDataProviderProtocol {
    func extractOperationData(
        replacingWith newFee: BigUInt?,
        calculatorFactory: PriceHistoryCalculatorFactoryProtocol,
        progressClosure: @escaping (OperationDetailsModel.OperationData?) -> Void
    ) {
        clear(cancellable: &addressCall)

        guard let accountAddress = accountAddress else {
            progressClosure(nil)
            return
        }

        let feeAsset = if let feeAssetId = transaction.feeAssetId {
            chainAsset.chain.asset(for: feeAssetId)
        } else {
            chainAsset.chain.utilityAsset()
        }

        let priceCalculator = calculatorFactory.createPriceCalculator(for: chainAsset.asset.priceId)
        let feePriceCalculator = calculatorFactory.createPriceCalculator(for: feeAsset?.priceId)

        let isOutgoing = transaction.type(
            for: accountAddress,
            chainAssetId: chainAsset.chainAssetId
        ) == .outgoing

        let amount = transaction.amountInPlankIntOrZero
        let priceData = priceCalculator?.calculatePrice(for: UInt64(bitPattern: transaction.timestamp)).map {
            PriceData.amount($0)
        }

        let fee = newFee ?? transaction.feeInPlankIntOrZero
        let feePriceData = feePriceCalculator?.calculatePrice(for: UInt64(bitPattern: transaction.timestamp)).map {
            PriceData.amount($0)
        }

        let currentDisplayAddress = DisplayAddress(
            address: accountAddress,
            username: selectedAccount.chainAccount.name
        )

        let txId = transaction.txHash

        fetchPeerAddress(for: accountAddress) { otherDisplayAddress in
            guard let otherDisplayAddress else {
                progressClosure(nil)
                return
            }

            let model = OperationTransferModel(
                txHash: txId,
                amount: amount,
                amountPriceData: priceData,
                fee: fee,
                feeAssetId: feeAsset?.assetId,
                feePriceData: feePriceData,
                sender: isOutgoing ? currentDisplayAddress : otherDisplayAddress,
                receiver: isOutgoing ? otherDisplayAddress : currentDisplayAddress,
                outgoing: isOutgoing
            )

            progressClosure(.transfer(model))
        }
    }
}
