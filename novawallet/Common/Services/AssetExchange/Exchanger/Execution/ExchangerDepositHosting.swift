import Foundation
import Operation_iOS

struct ExchangerDepositRequest {
    let chainAsset: ChainAsset
    let amount: Balance
    var recipient: AccountAddress
    let feeAsset: ChainAssetId
    let preservesAccount: Bool
}

enum ExchangerDepositOutcome {
    case sent(txHash: String)
    case unconfirmed(txHash: String, reason: Error)
    case failed(txHash: String?, error: Error)
}

protocol ExchangerDepositHosting {
    var senderAccount: ChainAccountResponse { get }
    var orderApproval: ExchangerOrderApproving? { get }

    func createFeeWrapper(for request: ExchangerDepositRequest) -> CompoundOperationWrapper<AssetExchangeOperationFee>

    func createDepositWrapper(
        for request: ExchangerDepositRequest,
        submissionGuard: TransactionSubmissionGuard
    ) -> CompoundOperationWrapper<ExchangerDepositOutcome>
}

protocol ExchangerDepositHostFactoryProtocol {
    func createHost(for chainAsset: ChainAsset) throws -> ExchangerDepositHosting
}

enum ExchangerDepositCapability {
    static func canDeposit(_ chainAsset: ChainAsset) -> Bool {
        let chain = chainAsset.chain
        let assetType = AssetType(rawType: chainAsset.asset.type)

        if chain.isPureEvm {
            switch assetType {
            case .evmNative:
                return true
            case .evmAsset:
                return chainAsset.asset.evmContractAddress != nil
            case .statemine, .orml, .equilibrium, .ormlHydrationEvm, .none:
                return false
            }
        }

        guard chain.hasSubstrateRuntime, !chain.isEthereumBased else {
            return false
        }

        switch assetType {
        case .none, .statemine:
            return true
        case .orml, .evmAsset, .evmNative, .equilibrium, .ormlHydrationEvm:
            return false
        }
    }
}
