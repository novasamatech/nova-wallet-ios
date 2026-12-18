import Foundation
import BigInt
import Operation_iOS

enum OperationDetailsInteractorError: Error {
    case unsupportTxType
}

class OperationDetailsBaseInteractor: AccountFetching, AnyCancellableCleaning {
    weak var presenter: OperationDetailsInteractorOutputProtocol?

    let transaction: TransactionHistoryItem
    let chainAsset: ChainAsset

    var chain: ChainModel { chainAsset.chain }

    let transactionLocalSubscriptionFactory: TransactionLocalSubscriptionFactoryProtocol
    let priceLocalSubscriptionFactory: PriceProviderFactoryProtocol
    let operationDataProvider: OperationDetailsDataProviderProtocol
    var priceProviders: [AssetModel.PriceId: AnySingleValueProvider<PriceHistory>] = [:]

    private var transactionProvider: StreamableProvider<TransactionHistoryItem>?
    private var priceCalculators: [AssetModel.PriceId: TokenPriceCalculatorProtocol] = [:]
    private var calculatorFactory = PriceHistoryCalculatorFactory()

    init(
        transaction: TransactionHistoryItem,
        chainAsset: ChainAsset,
        transactionLocalSubscriptionFactory: TransactionLocalSubscriptionFactoryProtocol,
        currencyManager: CurrencyManagerProtocol,
        priceLocalSubscriptionFactory: PriceProviderFactoryProtocol,
        operationDataProvider: OperationDetailsDataProviderProtocol
    ) {
        self.transaction = transaction
        self.chainAsset = chainAsset
        self.transactionLocalSubscriptionFactory = transactionLocalSubscriptionFactory
        self.priceLocalSubscriptionFactory = priceLocalSubscriptionFactory
        self.operationDataProvider = operationDataProvider
        self.currencyManager = currencyManager
    }

    private var updatableProvider: OperationDetailsTransactionUpdating? {
        operationDataProvider as? OperationDetailsTransactionUpdating
    }

    private func extractStatus(from status: TransactionHistoryItem.Status) -> OperationDetailsModel.Status {
        switch status {
        case .success:
            return .completed
        case .pending:
            return .pending
        case .failed:
            return .failed
        }
    }

    private func provideModel(for update: TransactionHistoryItem? = nil) {
        if let update, let updatableProvider, !updatableProvider.apply(transaction: update) {
            return
        }

        let current = updatableProvider?.transaction ?? transaction
        let status = extractStatus(from: update?.status ?? current.status)
        let time = Date(timeIntervalSince1970: TimeInterval(current.timestamp))
        let newFee = update?.fee.flatMap { BigUInt($0) }

        operationDataProvider.extractOperationData(
            replacingWith: newFee,
            calculatorFactory: calculatorFactory
        ) { [weak self] operationData in
            if let operationData {
                let details = OperationDetailsModel(time: time, status: status, operation: operationData)
                self?.presenter?.didReceiveDetails(result: .success(details))
            } else {
                let error = OperationDetailsInteractorError.unsupportTxType
                self?.presenter?.didReceiveDetails(result: .failure(error))
            }
        }
    }

    func setupPriceHistorySubscription() {
        fatalError("This function should be overriden")
    }
}

extension OperationDetailsBaseInteractor: OperationDetailsInteractorInputProtocol {
    func setup() {
        provideModel()

        transactionProvider = subscribeToTransaction(for: transaction.identifier, chainId: chain.chainId)

        setupPriceHistorySubscription()
    }
}

extension OperationDetailsBaseInteractor: TransactionLocalStorageSubscriber,
    TransactionLocalSubscriptionHandler {
    func handleTransactions(result: Result<[DataProviderChange<TransactionHistoryItem>], Error>) {
        switch result {
        case let .success(changes):
            if let transaction = changes.reduceToLastChange() {
                provideModel(for: transaction)
            }
        case let .failure(error):
            presenter?.didReceiveDetails(result: .failure(error))
        }
    }
}

extension OperationDetailsBaseInteractor: PriceLocalStorageSubscriber, PriceLocalSubscriptionHandler {
    func handlePriceHistory(
        result: Result<PriceHistory?, Error>,
        priceId: AssetModel.PriceId
    ) {
        switch result {
        case let .success(history):
            if let history = history {
                calculatorFactory.replace(history: history, priceId: priceId)
                provideModel()
            }
        case let .failure(error):
            presenter?.didReceiveDetails(result: .failure(error))
        }
    }
}

extension OperationDetailsBaseInteractor: SelectedCurrencyDepending {
    func applyCurrency() {
        if presenter != nil {
            setupPriceHistorySubscription()
        }
    }
}
