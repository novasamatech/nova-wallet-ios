import Foundation
import Operation_iOS
import BigInt
import SubstrateSdk

struct EvmGiftBalanceQueryFactory: WalletRemoteQueryWrapperFactoryProtocol {
    let chainRegistry: ChainRegistryProtocol
    var timeout = JSONRPCTimeout.withNodeSwitch

    func queryBalance(
        for accountId: AccountId,
        chainAsset: ChainAsset
    ) -> CompoundOperationWrapper<AssetBalance> {
        do {
            let query = try createQuery(for: accountId, chainAsset: chainAsset)
            let result = ClosureOperation<AssetBalance> {
                let value = try query.extractNoCancellableResultData()

                guard let amount = BigUInt.fromHexString(value) else {
                    throw WalletRemoteQueryWrapperFactoryError.unexpectedBalanceValue
                }

                return AssetBalance(evmBalance: amount, accountId: accountId, chainAssetId: chainAsset.chainAssetId)
            }

            result.addDependency(query)

            return CompoundOperationWrapper(targetOperation: result, dependencies: [query])
        } catch {
            return .createWithError(error)
        }
    }

    private func createQuery(for accountId: AccountId, chainAsset: ChainAsset) throws -> BaseOperation<String> {
        let connection = try chainRegistry.getConnectionOrError(for: chainAsset.chain.chainId)
        let holder = try accountId.toAddress(using: chainAsset.chain.chainFormat)

        if chainAsset.asset.isEvmNative {
            return JSONRPCOperation(
                engine: connection,
                method: EvmBalanceMessage.method,
                parameters: EvmBalanceMessage.Params(holder: holder, block: .latest),
                timeout: timeout
            )
        }

        guard let contract = chainAsset.asset.evmContractAddress else {
            throw WalletRemoteQueryWrapperFactoryError.unsupported
        }

        return JSONRPCOperation(
            engine: connection,
            method: EvmQueryMessage.method,
            parameters: try EvmQueryContractMessageFactory().erc20Balance(of: holder, contractAddress: contract),
            timeout: timeout
        )
    }
}

extension WalletRemoteQueryWrapperFactoryProtocol {
    func queryGiftGasBalance(
        for accountId: AccountId,
        chain: ChainModel
    ) -> CompoundOperationWrapper<AssetBalance> {
        guard let native = chain.assets.first(where: { $0.isEvmNative }) else {
            return .createWithError(WalletRemoteQueryWrapperFactoryError.unsupported)
        }

        return queryBalance(for: accountId, chainAsset: ChainAsset(chain: chain, asset: native))
    }
}
