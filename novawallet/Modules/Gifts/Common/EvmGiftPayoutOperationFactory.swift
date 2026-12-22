import Foundation
import BigInt
import Operation_iOS
import SubstrateSdk

struct EvmGiftPayoutOperationFactory {
    let chainRegistry: ChainRegistryProtocol
    let repositoryFactory: SubstrateRepositoryFactoryProtocol
    let operationQueue: OperationQueue

    func createWrapper(for gift: GiftModel) -> CompoundOperationWrapper<AccountId?> {
        do {
            let query = try EvmGiftPayoutQuery(gift: gift, factory: self)
            return .init(targetOperation: LongrunOperation(longrun: AnyLongrun(longrun: query)))
        } catch {
            return .createWithError(error)
        }
    }
}

private final class EvmGiftPayoutQuery: Longrunable {
    typealias ResultType = AccountId?
    typealias Completion = (Result<ResultType, Error>) -> Void

    private struct Block: Decodable {
        let hash: String
        @HexCodable var number: BigUInt
        let transactions: [EthereumBlockObject.Transaction]
    }

    private static let maximumDistance: UInt64 = 1 << 16

    private let gift: GiftModel
    private let history: AnyDataProviderRepository<TransactionHistoryItem>
    private let rpc: EvmWebSocketOperationFactory
    private let operationQueue: OperationQueue
    private let workQueue = DispatchQueue(label: "io.novasama.gift.payout", qos: .utility)
    private let call = CancellableCallStore()
    private var completion: Completion?
    private var cancelled = false

    init(gift: GiftModel, factory: EvmGiftPayoutOperationFactory) throws {
        self.gift = gift
        operationQueue = factory.operationQueue

        let chainId = gift.chainAssetId.chainId
        let connection = try factory.chainRegistry.getOneShotConnectionOrError(for: chainId)
        history = factory.repositoryFactory.createCustomAssetTxRepository(
            for: try gift.giftAccountId.toAddress(using: .ethereum),
            chainId: chainId,
            assetId: gift.chainAssetId.assetId,
            source: .evmNative
        )
        rpc = EvmWebSocketOperationFactory(connection: connection, timeout: JSONRPCTimeout.withNodeSwitch)
    }

    func start(with completionClosure: @escaping Completion) {
        workQueue.async {
            guard !self.cancelled else { return }

            self.completion = completionClosure
            let count = self.rpc.createTransactionsCountOperation(for: self.gift.giftAccountId, block: .latest)
            self.request(count) { result in
                guard result.wrappedValue > 0 else { return self.finish(.success(nil)) }

                self.locatePayout(nonce: result.wrappedValue)
            }
        }
    }

    func cancel() {
        workQueue.async {
            self.cancelled = true
            self.completion = nil
            self.call.cancel()
        }
    }
}

private extension EvmGiftPayoutQuery {
    func request<T>(_ operation: BaseOperation<T>, then next: @escaping (T) -> Void) {
        execute(
            operation: operation,
            inOperationQueue: operationQueue,
            backingCallIn: call,
            runningCallbackIn: workQueue
        ) { [weak self] result in
            switch result {
            case let .success(value):
                next(value)
            case let .failure(error):
                self?.finish(.failure(error))
            }
        }
    }

    func finish(_ result: Result<ResultType, Error>) {
        let callback = completion
        completion = nil
        callback?(result)
    }

    func isCandidate(_ item: TransactionHistoryItem) -> Bool {
        item.status == .success && item.blockNumber != nil && item.callPath == .evmNativeTransfer &&
            item.amountInPlankIntOrZero > gift.amount && (try? item.sender.toEthereumAccountId()) == gift.giftAccountId
    }

    func locatePayout(nonce: BigUInt) {
        request(history.fetchAllOperation(with: .init())) { items in
            if let number = items.first(where: self.isCandidate)?.blockNumber {
                return self.verify(blockNumber: number)
            }

            let height = JSONRPCListOperation<HexCodable<BigUInt>>(
                engine: self.rpc.connection,
                method: EthereumMethod.blockNumber.rawValue,
                parameters: [],
                timeout: self.rpc.timeout
            )
            self.request(height) { result in
                guard let tip = UInt64(exactly: result.wrappedValue) else {
                    return self.finish(.failure(CommonError.dataCorruption))
                }

                self.findRange(endingAt: tip, nonce: nonce, distance: 1)
            }
        }
    }

    func count(at number: UInt64, then next: @escaping (BigUInt) -> Void) {
        let count = JSONRPCListOperation<HexCodable<BigUInt>>(
            engine: rpc.connection,
            method: EthereumMethod.transactionCount.rawValue,
            parameters: [gift.giftAccountId.toHex(includePrefix: true), BigUInt(number).toHexString()],
            timeout: rpc.timeout
        )
        request(count) { next($0.wrappedValue) }
    }

    // Nonce changes locate one candidate block. Only its transfer and matching receipt can prove a payout.
    func findRange(endingAt high: UInt64, nonce: BigUInt, distance: UInt64) {
        guard high > 0, distance <= Self.maximumDistance else { return finish(.success(nil)) }

        let low = high - min(high, distance)
        count(at: low) { count in
            if count >= nonce {
                self.findRange(endingAt: low, nonce: nonce, distance: distance * 16)
            } else {
                self.findBlock(from: low + 1, to: high, nonce: nonce)
            }
        }
    }

    func findBlock(from low: UInt64, to high: UInt64, nonce: BigUInt) {
        guard low < high else { return verify(blockNumber: high) }

        let middle = low + (high - low) / 2
        count(at: middle) { count in
            if count >= nonce {
                self.findBlock(from: low, to: middle, nonce: nonce)
            } else {
                self.findBlock(from: middle + 1, to: high, nonce: nonce)
            }
        }
    }

    func verify(blockNumber: UInt64) {
        let number = BigUInt(blockNumber)
        let block = JSONRPCOperation<JSON, Block>(
            engine: rpc.connection,
            method: EthereumMethod.blockByNumber.rawValue,
            parameters: .arrayValue([.stringValue(number.toHexString()), .boolValue(true)]),
            timeout: rpc.timeout
        )
        request(block) { result in
            // An untracked reclaim can pay up to the face value, including to a self-claim destination.
            guard result.number == number, self.gift.amount > 0,
                  let transfer = result.transactions.last(where: {
                      $0.sender == self.gift.giftAccountId && $0.isNativeTransfer && $0.amount > self.gift.amount
                  }),
                  transfer.hash.contains(where: { $0 != 0 }),
                  let recipient = transfer.recepient, recipient.count == self.gift.giftAccountId.count,
                  recipient.contains(where: { $0 != 0 }), recipient != self.gift.giftAccountId else {
                return self.finish(.success(nil))
            }

            let hash = transfer.hash.toHex(includePrefix: true)
            self.request(self.rpc.createTransactionReceiptOperation(for: hash)) { receipt in
                guard let receipt else { return self.finish(.failure(CommonError.noDataRetrieved)) }

                guard let receipt = receipt.validated(for: hash), receipt.isSuccess == true,
                      receipt.blockNumberValue == blockNumber,
                      receipt.blockHash.lowercased() == result.hash.lowercased()
                else { return self.finish(.success(nil)) }

                self.finish(.success(recipient))
            }
        }
    }
}
