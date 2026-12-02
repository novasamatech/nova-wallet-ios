import Foundation
import Operation_iOS
import SubstrateSdk

final class PoolStakingHistoryFiltersProvider {
    let chainAsset: ChainAsset
    let poolsRuntimeFactory: PoolsRuntimeOperationFactoryProtocol
    let poolOperationsMode: PoolOperationsHistoryModeProtocol

    init(
        chainAsset: ChainAsset,
        poolsRuntimeFactory: PoolsRuntimeOperationFactoryProtocol,
        poolOperationsMode: PoolOperationsHistoryModeProtocol
    ) {
        self.chainAsset = chainAsset
        self.poolsRuntimeFactory = poolsRuntimeFactory
        self.poolOperationsMode = poolOperationsMode
    }
}

extension PoolStakingHistoryFiltersProvider: TransactionHistoryFilterProviderProtocol {
    // The history is not shown before its filters are known, so they do not wait for the runtime: without
    // it there are no pool accounts to tell, and the filters are asked for again when it changes. Whether
    // the transfers of those accounts are hidden at a given moment is up to the mode of the history.
    func createFiltersWrapper() -> CompoundOperationWrapper<[TransactionHistoryLocalFilterProtocol]> {
        let codingFactoryWrapper = poolsRuntimeFactory.createPoolsCodingFactoryWrapper(for: chainAsset)

        // without a coder factory this operation fails and its result is not read
        let constantOperation = StorageConstantOperation<BytesCodable>(path: NominationPools.palletIdPath)
        constantOperation.configurationBlock = {
            do {
                constantOperation.codingFactory = try codingFactoryWrapper.targetOperation
                    .extractNoCancellableResultData()
            } catch {
                constantOperation.result = .failure(error)
            }
        }

        constantOperation.addDependency(codingFactoryWrapper.targetOperation)

        let mode = poolOperationsMode

        let mergeOperation = ClosureOperation<[TransactionHistoryLocalFilterProtocol]> { [chainAsset, mode] in
            // without pools there are neither pool accounts to hide nor a pallet id to read
            guard try codingFactoryWrapper.targetOperation.extractNoCancellableResultData() != nil else {
                return []
            }

            let palletId = try constantOperation.extractNoCancellableResultData().wrappedValue

            let accountPrefix = try NominationPools.derivedAccountPrefix(for: palletId)

            let poolAccountsFilter = TransactionHistoryAccountPrefixFilter(
                accountPrefix: accountPrefix,
                chainAsset: chainAsset
            )

            let filter = TransactionHistoryPoolTransfersFilter(
                poolAccountsFilter: poolAccountsFilter,
                poolOperationsMode: mode
            )

            return [filter]
        }

        mergeOperation.addDependency(codingFactoryWrapper.targetOperation)
        mergeOperation.addDependency(constantOperation)

        return codingFactoryWrapper
            .insertingTail(operation: constantOperation)
            .insertingTail(operation: mergeOperation)
    }
}
