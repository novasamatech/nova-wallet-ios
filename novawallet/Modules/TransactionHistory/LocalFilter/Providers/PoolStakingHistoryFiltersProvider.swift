import Foundation
import Operation_iOS
import SubstrateSdk

final class PoolStakingHistoryFiltersProvider {
    let chainAsset: ChainAsset
    let poolsRuntimeFactory: PoolsRuntimeOperationFactoryProtocol

    init(chainAsset: ChainAsset, poolsRuntimeFactory: PoolsRuntimeOperationFactoryProtocol) {
        self.chainAsset = chainAsset
        self.poolsRuntimeFactory = poolsRuntimeFactory
    }
}

extension PoolStakingHistoryFiltersProvider: TransactionHistoryFilterProviderProtocol {
    // The history is not shown before its filters are known, so they do not wait for the runtime: without
    // it transfers of pool accounts are not hidden, and the filters are asked for again when it changes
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

        let mergeOperation = ClosureOperation<[TransactionHistoryLocalFilterProtocol]> { [chainAsset] in
            // without pools there are neither pool accounts to hide nor a pallet id to read
            guard try codingFactoryWrapper.targetOperation.extractNoCancellableResultData() != nil else {
                return []
            }

            let palletId = try constantOperation.extractNoCancellableResultData().wrappedValue

            let accountPrefix = try NominationPools.derivedAccountPrefix(for: palletId)

            let filter = TransactionHistoryAccountPrefixFilter(accountPrefix: accountPrefix, chainAsset: chainAsset)

            return [filter]
        }

        mergeOperation.addDependency(codingFactoryWrapper.targetOperation)
        mergeOperation.addDependency(constantOperation)

        return codingFactoryWrapper
            .insertingTail(operation: constantOperation)
            .insertingTail(operation: mergeOperation)
    }
}
