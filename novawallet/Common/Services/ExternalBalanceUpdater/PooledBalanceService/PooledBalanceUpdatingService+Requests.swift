import Foundation
import SubstrateSdk
import Operation_iOS

extension PooledBalanceUpdatingService {
    func createPalletIdWrapper(
        for runtimeService: RuntimeCodingServiceProtocol
    ) -> CompoundOperationWrapper<Data> {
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

        let mapOperation = ClosureOperation<Data> {
            try palletIdOperation.extractNoCancellableResultData().wrappedValue
        }

        mapOperation.addDependency(palletIdOperation)

        return CompoundOperationWrapper(
            targetOperation: mapOperation,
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
