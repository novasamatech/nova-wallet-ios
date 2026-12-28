import Foundation
import BigInt

protocol EvmTransactionFeeProxyDelegate: AnyObject {
    func didReceiveFee(result: Result<EvmFeeModel, Error>, for identifier: TransactionFeeId)
}

protocol EvmTransactionFeeProxyProtocol: AnyObject {
    var delegate: EvmTransactionFeeProxyDelegate? { get set }

    func estimateFee(
        using service: EvmTransactionServiceProtocol,
        reuseIdentifier: TransactionFeeId,
        setupBy closure: @escaping EvmTransactionBuilderClosure
    )
    func invalidate()
}

final class EvmTransactionFeeProxy {
    private typealias Cache = TransactionFeeProxy<EvmFeeModel>
    private typealias StateKey = Cache.StateKey

    private var cache = Cache()
    private var currentKey: StateKey?
    private var requestId = UUID()

    weak var delegate: EvmTransactionFeeProxyDelegate?

    private func handle(result: Result<EvmFeeModel, Error>, for stateKey: StateKey) {
        cache.update(result: result, for: stateKey)

        delegate?.didReceiveFee(result: result, for: stateKey.reuseIdentifier)
    }
}

extension EvmTransactionFeeProxy: EvmTransactionFeeProxyProtocol {
    func invalidate() {
        cache = Cache()
        currentKey = nil
        requestId = UUID()
    }

    func estimateFee(
        using service: EvmTransactionServiceProtocol,
        reuseIdentifier: TransactionFeeId,
        setupBy closure: @escaping EvmTransactionBuilderClosure
    ) {
        let stateKey = StateKey(reuseIdentifier: reuseIdentifier, chainAssetId: nil)

        if currentKey == stateKey, case .loading = cache.getCachedState(for: stateKey) {
            return
        }

        requestId = UUID()
        currentKey = stateKey

        if case let .loaded(result) = cache.getCachedState(for: stateKey) {
            delegate?.didReceiveFee(result: result, for: reuseIdentifier)
            return
        }

        cache.setCachedState(.loading, for: stateKey)

        service.estimateFee(closure, runningIn: .main) { [weak self, requestId] result in
            guard let self, self.requestId == requestId else { return }

            self.handle(result: result, for: stateKey)
        }
    }
}
