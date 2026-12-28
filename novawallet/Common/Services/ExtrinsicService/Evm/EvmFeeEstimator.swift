import Foundation
import BigInt
import Operation_iOS

struct EvmFeeEstimator {
    let gasLimitProvider: EvmGasLimitProviderProtocol
    let dynamicProvider: EvmEip1559PriceProviderProtocol?
    let legacyProvider: EvmGasPriceProviderProtocol
    let operationQueue: OperationQueue

    func estimate(
        for transaction: EthereumTransaction,
        runningIn queue: DispatchQueue,
        completion: @escaping EvmEstimateFeeClosure
    ) {
        let gas = gasLimitProvider.getGasLimitWrapper(for: transaction)

        guard let dynamic = dynamicProvider?.getEip1559PriceWrapper() else {
            estimateLegacy(gas: gas, runningIn: queue, completion: completion)
            return
        }

        let resolve = ClosureOperation<Quote> {
            let limit = try Self.gasLimit(from: gas)

            do {
                let price = try dynamic.targetOperation.extractNoCancellableResultData()
                let cap = price.fees.maxFeePerGas
                guard cap > 0, cap.bitWidth <= 256, price.expectedGasPrice > 0,
                      price.fees.maxPriorityFeePerGas <= cap, price.baseFee <= cap else {
                    return .fallback(limit)
                }

                return .dynamic(EvmFeeModel(gasLimit: limit, eip1559: price))
            } catch BaseOperationError.parentOperationCancelled {
                throw BaseOperationError.parentOperationCancelled
            } catch let error as URLError where error.code == .cancelled {
                throw error
            } catch {
                return .fallback(limit)
            }
        }

        resolve.addDependency(gas.targetOperation)
        resolve.addDependency(dynamic.targetOperation)

        let wrapper = CompoundOperationWrapper(
            targetOperation: resolve,
            dependencies: gas.allOperations + dynamic.allOperations
        )

        execute(wrapper: wrapper, inOperationQueue: operationQueue, runningCallbackIn: queue) { result in
            switch result {
            case let .success(.dynamic(fee)):
                completion(.success(fee))
            case let .success(.fallback(limit)):
                estimateLegacy(gas: .createWithResult(limit), runningIn: queue, completion: completion)
            case let .failure(error):
                completion(.failure(error))
            }
        }
    }
}

private extension EvmFeeEstimator {
    enum Quote {
        case dynamic(EvmFeeModel)
        case fallback(BigUInt)
    }

    static func gasLimit(from wrapper: CompoundOperationWrapper<BigUInt>) throws -> BigUInt {
        let limit = try wrapper.targetOperation.extractNoCancellableResultData()

        guard limit > 0, limit.bitWidth <= 64 else {
            throw CommonError.dataCorruption
        }

        return limit
    }

    func estimateLegacy(
        gas: CompoundOperationWrapper<BigUInt>,
        runningIn queue: DispatchQueue,
        completion: @escaping EvmEstimateFeeClosure
    ) {
        let legacy = legacyProvider.getGasPriceWrapper()
        let resolve = ClosureOperation<EvmFeeModel> {
            let limit = try Self.gasLimit(from: gas)
            let price = try legacy.targetOperation.extractNoCancellableResultData()

            guard price > 0, price.bitWidth <= 256 else {
                throw CommonError.dataCorruption
            }

            return EvmFeeModel(gasLimit: limit, gasPrice: price)
        }

        resolve.addDependency(gas.targetOperation)
        resolve.addDependency(legacy.targetOperation)

        let wrapper = CompoundOperationWrapper(
            targetOperation: resolve,
            dependencies: gas.allOperations + legacy.allOperations
        )

        execute(
            wrapper: wrapper,
            inOperationQueue: operationQueue,
            runningCallbackIn: queue,
            callbackClosure: completion
        )
    }
}
