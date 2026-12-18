import Foundation

protocol MultiExtrinsicFeeProxyDelegate: AnyObject {
    func didReceiveTotalFee(result: Result<ExtrinsicFeeProtocol, Error>, for identifier: TransactionFeeId)
}

protocol MultiExtrinsicFeeProxyProtocol: AnyObject {
    var delegate: MultiExtrinsicFeeProxyDelegate? { get set }

    func estimateFee(
        from extrinsicSplitter: ExtrinsicSplitting,
        service: ExtrinsicServiceProtocol,
        reuseIdentifier: TransactionFeeId,
        payingIn chainAssetId: ChainAssetId?
    )
}

final class MultiExtrinsicFeeProxy: TransactionFeeProxy<ExtrinsicFeeProtocol> {
    weak var delegate: MultiExtrinsicFeeProxyDelegate?
}

extension MultiExtrinsicFeeProxy: MultiExtrinsicFeeProxyProtocol {
    func estimateFee(
        from extrinsicSplitter: ExtrinsicSplitting,
        service: ExtrinsicServiceProtocol,
        reuseIdentifier: TransactionFeeId,
        payingIn chainAssetId: ChainAssetId?
    ) {
        let stateKey = StateKey(reuseIdentifier: reuseIdentifier, chainAssetId: chainAssetId)

        if let state = getCachedState(for: stateKey) {
            if case let .loaded(result) = state {
                delegate?.didReceiveTotalFee(result: result, for: reuseIdentifier)
            }

            return
        }

        setCachedState(.loading, for: stateKey)

        service.estimateFeeWithSplitter(
            extrinsicSplitter,
            runningIn: .main
        ) { [weak self] result in
            let totalFee = result.convertToTotalFee()
            self?.update(result: totalFee, for: stateKey)
            self?.delegate?.didReceiveTotalFee(result: totalFee, for: reuseIdentifier)
        }
    }
}
