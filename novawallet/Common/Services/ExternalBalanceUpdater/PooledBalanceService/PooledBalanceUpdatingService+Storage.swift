import Foundation
import Operation_iOS

extension PooledBalanceUpdatingService {
    func saveState(_ state: PooledBalanceState?) {
        guard let state else {
            removeStoredStake()
            return
        }

        guard let stake = state.stakeNotIncludedIntoDelegatedStaking else {
            return
        }

        let item = PooledAssetBalance(
            chainAssetId: chainAsset.chainAssetId,
            accountId: accountId,
            amount: stake,
            poolId: state.poolId
        )

        let saveOperation = repository.saveOperation({ [item] }, { [] })

        executeSaving(CompoundOperationWrapper(targetOperation: saveOperation))
    }

    func removeStoredStake() {
        let identifier = PooledAssetBalance.createIdentifier(from: chainAsset.chainAssetId, accountId: accountId)

        let fetchOperation = repository.fetchOperation(by: { identifier }, options: RepositoryFetchOptions())

        // most networks have no pools and most accounts are in no pool: nothing is written when nothing is kept
        let removeOperation = repository.saveOperation({ [] }, {
            try fetchOperation.extractNoCancellableResultData() != nil ? [identifier] : []
        })

        removeOperation.addDependency(fetchOperation)

        executeSaving(CompoundOperationWrapper(targetOperation: removeOperation, dependencies: [fetchOperation]))
    }

    func executeSaving(_ wrapper: CompoundOperationWrapper<Void>) {
        execute(
            wrapper: wrapper,
            inOperationQueue: operationQueue,
            runningCallbackIn: workingQueue
        ) { [weak self] result in
            switch result {
            case .success:
                self?.complete(nil)
            case let .failure(error):
                self?.complete(error)
            }
        }
    }
}
