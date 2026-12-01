import Foundation
import Operation_iOS

protocol PoolsRuntimeOperationFactoryProtocol {
    /// The coder factory of the token's runtime when that runtime has nomination pools. Nil when the token
    /// cannot have pools, the runtime has none, or the runtime is not known at the moment.
    func createPoolsCodingFactoryWrapper(
        for chainAsset: ChainAsset
    ) -> CompoundOperationWrapper<RuntimeCoderFactoryProtocol?>
}

/// Tells the history of a token whether its network has nomination pools. Pool rewards and the transfers of
/// pool accounts follow the runtime, whatever the staking config lists. The history never waits for the
/// runtime and never fails because of it: while the runtime is not built, or its request fails, the answer
/// is "no pools", and whoever asked is expected to ask again when the runtime changes.
final class PoolsRuntimeOperationFactory {
    let chainRegistry: ChainRegistryProtocol
    let logger: LoggerProtocol

    init(chainRegistry: ChainRegistryProtocol, logger: LoggerProtocol) {
        self.chainRegistry = chainRegistry
        self.logger = logger
    }
}

extension PoolsRuntimeOperationFactory: PoolsRuntimeOperationFactoryProtocol {
    func createPoolsCodingFactoryWrapper(
        for chainAsset: ChainAsset
    ) -> CompoundOperationWrapper<RuntimeCoderFactoryProtocol?> {
        // The chain is taken from the registry at the moment of the question: the one in `chainAsset` is
        // what the screen was opened with, and its sync mode may have changed since.
        guard
            chainAsset.asset.isUtility,
            let chain = chainRegistry.getChain(for: chainAsset.chain.chainId),
            chain.canHaveNominationPools(for: chainAsset.asset),
            let runtimeProvider = chainRegistry.getRuntimeProvider(for: chain.chainId),
            runtimeProvider.hasSnapshot else {
            return .createWithResult(nil)
        }

        let codingFactoryOperation = runtimeProvider.fetchCoderFactoryOperation()

        let supportOperation = ClosureOperation<RuntimeCoderFactoryProtocol?> { [logger] in
            do {
                let codingFactory = try codingFactoryOperation.extractNoCancellableResultData()

                return NominationPools.isSupported(by: codingFactory) ? codingFactory : nil
            } catch {
                logger.warning("History of \(chainAsset.chain.name) goes without pool operations: \(error)")

                return nil
            }
        }

        supportOperation.addDependency(codingFactoryOperation)

        return CompoundOperationWrapper(
            targetOperation: supportOperation,
            dependencies: [codingFactoryOperation]
        )
    }
}
