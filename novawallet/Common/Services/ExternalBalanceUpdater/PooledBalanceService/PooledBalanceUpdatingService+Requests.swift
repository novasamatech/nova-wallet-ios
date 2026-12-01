import Foundation
import SubstrateSdk
import Operation_iOS

extension PooledBalanceUpdatingService {
    func createStateParamsWrapper(
        for runtimeService: RuntimeCodingServiceProtocol
    ) -> CompoundOperationWrapper<StateParams> {
        let codingFactoryOperation = runtimeService.fetchCoderFactoryOperation()
        let palletIdOperation = StorageConstantOperation<BytesCodable>(
            path: NominationPools.palletIdPath,
            fallbackValue: nil
        )

        palletIdOperation.configurationBlock = {
            do {
                palletIdOperation.codingFactory = try codingFactoryOperation.extractNoCancellableResultData()
            } catch {
                palletIdOperation.result = .failure(error)
            }
        }

        palletIdOperation.addDependency(codingFactoryOperation)

        let mergeOperation = ClosureOperation<StateParams> {
            let palletId = try palletIdOperation.extractNoCancellableResultData().wrappedValue
            let codingFactory = try codingFactoryOperation.extractNoCancellableResultData()

            let supportsDelegatedStaking = codingFactory.hasStorage(for: DelegatedStakingPallet.delegatorsPath)

            return StateParams(palletId: palletId, supportsDelegatedStaking: supportsDelegatedStaking)
        }

        mergeOperation.addDependency(palletIdOperation)
        mergeOperation.addDependency(codingFactoryOperation)

        return CompoundOperationWrapper(
            targetOperation: mergeOperation,
            dependencies: [codingFactoryOperation, palletIdOperation]
        )
    }

    func prepareStateRequests(
        for poolAccountId: AccountId,
        poolId: NominationPools.PoolId,
        delegatorAccountId: AccountId,
        supportsDelegatedStaking: Bool
    ) -> [BatchStorageSubscriptionRequest] {
        let ledgerRequest = BatchStorageSubscriptionRequest(
            innerRequest: MapSubscriptionRequest(
                storagePath: Staking.stakingLedger,
                localKey: .empty,
                keyParamClosure: {
                    BytesCodable(wrappedValue: poolAccountId)
                }
            ),
            mappingKey: PooledBalanceStateChange.Key.ledger.rawValue
        )

        let subPoolsRequest = BatchStorageSubscriptionRequest(
            innerRequest: MapSubscriptionRequest(
                storagePath: NominationPools.subPoolsPath,
                localKey: .empty,
                keyParamClosure: {
                    StringScaleMapper(value: poolId)
                }
            ),
            mappingKey: PooledBalanceStateChange.Key.subpools.rawValue
        )

        let bondedPoolRequest = BatchStorageSubscriptionRequest(
            innerRequest: MapSubscriptionRequest(
                storagePath: NominationPools.bondedPoolPath,
                localKey: .empty,
                keyParamClosure: {
                    StringScaleMapper(value: poolId)
                }
            ),
            mappingKey: PooledBalanceStateChange.Key.bonded.rawValue
        )

        if supportsDelegatedStaking {
            let delegatedStakingRequest = BatchStorageSubscriptionRequest(
                innerRequest: MapSubscriptionRequest(
                    storagePath: DelegatedStakingPallet.delegatorsPath,
                    localKey: .empty,
                    keyParamClosure: {
                        BytesCodable(wrappedValue: delegatorAccountId)
                    }
                ),
                mappingKey: PooledBalanceStateChange.Key.stakingDelegation.rawValue
            )

            return [ledgerRequest, bondedPoolRequest, subPoolsRequest, delegatedStakingRequest]
        } else {
            return [ledgerRequest, bondedPoolRequest, subPoolsRequest]
        }
    }
}
