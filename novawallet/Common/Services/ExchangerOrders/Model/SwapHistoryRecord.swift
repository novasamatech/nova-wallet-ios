import Foundation
import Operation_iOS

struct SwapHistoryRecord: Equatable {
    let localId: UUID
    let metaId: MetaAccountModel.Id
    let createdAt: Date
    let payChainAssetId: ChainAssetId
    let receiveChainAssetId: ChainAssetId
    let feeChainAssetId: ChainAssetId
    var amountIn: Balance
    var amountOutEstimate: Balance
    var amountOutActual: Balance?
    var networkFee: Balance?
    var analyticsAmountBucket: String?
    let routeKind: SwapHistoryRouteKind
    var status: SwapHistoryStatus = .pending
    var legs: [SwapHistoryLeg]
    var txHashes: [SwapHistoryTxHash] = []
    var order: ExchangerOrderRecord?
}

struct SwapHistoryTxHash: Codable, Equatable {
    enum Kind: String, Codable {
        case failed
        case delayed
    }

    let chainId: ChainModel.Id
    let hash: ExtrinsicHash
    var kind: Kind?
}

enum SwapHistoryRouteKind: String {
    case onChain
    case exchanger
    case mixed
}

enum SwapHistoryStatus: String {
    case pending
    case completed
    case failed
    case refunded
    case expired
    case onHold
    case unknownResult

    var isFinal: Bool {
        switch self {
        case .completed, .failed, .refunded, .expired:
            return true
        case .pending, .onHold, .unknownResult:
            return false
        }
    }
}

struct SwapHistoryLeg: Codable, Equatable {
    enum Label: String, Codable {
        case swap
        case transfer
        case exchange
    }

    let assetOut: ChainAssetId
    let label: Label
    var networkFees: [ChainAssetId: Balance]?
    var failedStepPayAsset: ChainAssetId?
}

enum ExchangerLocalPhase: String {
    case depositSigning
    case depositFailed
    case handedOff
}

struct ExchangerOrderRecord: Equatable {
    let orderId: String
    var orderKey: ExchangerOrderKey?
    let payAsset: ChainAssetId
    let receiveAsset: ChainAssetId
    let payAmount: ExchangerAmount
    let depositAddress: String
    let payoutAddress: String
    let refundAddress: String
    var localPhase: ExchangerLocalPhase
    var depositTxHash: String?
    var finalHandledAt: Date?
    var tracked: ExchangerOrderTrackedState
}

struct ExchangerOrderTrackedState: Equatable {
    var state: ExchangerOrderState
    var pollAfterSeconds: Int
    var nextCheckAt: Date
    var createdAt: Date?
    var updatedAt: Date?
    var payAmountActual: ExchangerAmount?
    var receiveExpected: ExchangerAmount?
    var receiveActual: ExchangerAmount?
    var providerDepositTxHash: String?
    var payoutTxHash: String?
    var refundAmount: ExchangerAmount?
    var refundTxHash: String?
    var stageReachedAt: [String: Date] = [:]
    var notFoundSince: Date?
    var notFoundLastAt: Date?
    var notFoundCount: Int = 0
}

extension SwapHistoryRecord: Identifiable {
    var identifier: String { localId.uuidString }

    var balanceChainIds: Set<ChainModel.Id> {
        let endpoints = [payChainAssetId, receiveChainAssetId, feeChainAssetId]

        let route = Set((endpoints + legs.map(\.assetOut)).map(\.chainId))
        return route.union(networkFeeAmounts.keys.map(\.chainId))
    }

    var networkFeeAmounts: [ChainAssetId: Balance] {
        let amounts = legs.reduce(into: [ChainAssetId: Balance]()) { result, leg in
            guard let fees = leg.networkFees else { return }

            for (id, amount) in fees where amount > 0 {
                result[id, default: 0] += amount
            }
        }

        if amounts.isEmpty, let networkFee {
            return [feeChainAssetId: networkFee]
        }

        return amounts
    }
}

extension ExchangerOrderRecord: ExchangerOrderIdRedacting {
    var state: ExchangerOrderState { tracked.state }

    var hasDepositEvidence: Bool {
        let depositlessStages: Set<String> = [
            ExchangerOrderState.awaitingDeposit.rawValue,
            ExchangerOrderState.expired.rawValue
        ]

        return tracked.providerDepositTxHash != nil || tracked.payAmountActual != nil ||
            tracked.stageReachedAt.keys.contains { !depositlessStages.contains($0) }
    }

    var isDepositProvenAbsent: Bool {
        localPhase == .depositFailed && state == .awaitingDeposit && !hasDepositEvidence
    }
}

extension ExchangerOrderState {
    var rawValue: String {
        switch self {
        case .awaitingDeposit: "awaiting_deposit"
        case .confirming: "confirming"
        case .exchanging: "exchanging"
        case .onHold: "on_hold"
        case .unknown: "unknown"
        case .completed: "completed"
        case .refunded: "refunded"
        case .failed: "failed"
        case .expired: "expired"
        case let .unrecognized(value): value
        }
    }
}
