import Foundation

struct AssetExchangeFeeArgs {
    let route: AssetExchangeRoute
    let slippage: BigRational
    let feeAssetId: ChainAssetId
}

enum AssetExchangeFeeError: Error {
    case mismatchBetweenFeeAndRoute
}

struct AssetExchangeFee: Equatable {
    let route: AssetExchangeRoute
    let operationFees: [AssetExchangeOperationFee]
    let intermediateFeesInAssetIn: Balance
    let slippage: BigRational
    let feeAssetId: ChainAssetId
    let commission: AssetExchangeCommission?
}

extension AssetExchangeFee {
    func originPostsubmissionFeeInAsset(
        _ asset: ChainAsset,
        matchingPayer: AssetExchangeFeePayerMatcher = .selectedAccount
    ) -> Balance {
        guard let originFee = operationFees.first else {
            return 0
        }

        return originFee.postSubmissionFee.totalAmountIn(
            asset: asset.chainAssetId,
            matchingPayer: matchingPayer
        )
    }

    func originFeeInAsset(
        _ asset: ChainAsset,
        matchingPayer: AssetExchangeFeePayerMatcher = .selectedAccount
    ) -> Balance {
        guard let originFee = operationFees.first else {
            return 0
        }

        return originFee.totalAmountIn(asset: asset.chainAssetId, matchingPayer: matchingPayer)
    }

    func originExtrinsicFee() -> ExtrinsicFeeProtocol? {
        operationFees.first?.submissionFee
    }

    func postSubmissionFeeInAssetIn(
        _ assetIn: ChainAsset,
        matchingPayer: AssetExchangeFeePayerMatcher = .selectedAccount
    ) -> Balance {
        guard let originFee = operationFees.first else {
            return 0
        }

        let originFeeAmount = originFee.postSubmissionFee.totalAmountIn(
            asset: assetIn.chainAssetId,
            matchingPayer: matchingPayer
        )

        return originFeeAmount + intermediateFeesInAssetIn
    }

    func totalFeeInAssetIn(
        _ assetIn: ChainAsset,
        matchingPayer: AssetExchangeFeePayerMatcher = .selectedAccount
    ) -> Balance {
        guard let originFee = operationFees.first else {
            return 0
        }

        let originFeeAmount = originFee.totalAmountIn(
            asset: assetIn.chainAssetId,
            matchingPayer: matchingPayer
        )

        return originFeeAmount + intermediateFeesInAssetIn
    }

    var hasOriginPostSubmissionByAccount: Bool {
        guard let originFee = operationFees.first else {
            return false
        }

        return !originFee.postSubmissionFee.paidByAccount.isEmpty
    }

    var assetIdsWithFees: Set<ChainAssetId> {
        operationFees.reduce(into: Set<ChainAssetId>()) { result, fee in
            for (id, amount) in fee.groupedAmountByAsset() where amount > 0 {
                result.insert(id)
            }
        }
    }

    func displayTotal(
        matching operations: [AssetExchangeMetaOperationProtocol],
        priceStore: AssetExchangePriceStoring
    ) -> Total {
        Total.calculate(for: operationFees, chains: operations.map(\.assetIn.chain), priceStore: priceStore)
    }

    func totalInFeeAsset(
        _ feeAsset: ChainAsset,
        matching operations: [AssetExchangeMetaOperationProtocol],
        priceStore: AssetExchangePriceStoring
    ) -> Balance? {
        let id = feeAsset.chainAssetId
        let otherFees = Total.calculate(
            for: operationFees,
            chains: operations.map(\.assetIn.chain),
            priceStore: priceStore,
            excluding: id
        )

        guard case let .fiat(value, currencyId) = otherFees else { return nil }

        let native = operationFees.reduce(Balance(0)) { $0 + ($1.groupedAmountByAsset()[id] ?? 0) }
        guard value > 0 else { return native }

        let precision = feeAsset.assetDisplayInfo.assetPrecision
        guard
            let price = priceStore.fetchPrice(for: id),
            price.currencyId == currencyId,
            let rate = price.decimalRate, rate > 0,
            let converted = (value / rate).toSubstrateAmount(precision: precision),
            converted > 0,
            let amount = Decimal.fromSubstrateAmount(converted, precision: precision),
            amount * rate == value
        else {
            return nil
        }

        return native + converted
    }
}

extension AssetExchangeFee {
    enum Total {
        case fiat(Decimal, currencyId: Int?)
        case token(Decimal, AssetBalanceDisplayInfo)
        case unavailable

        static func calculate(
            for fees: [AssetExchangeOperationFee],
            chains: [ChainModel],
            priceStore: AssetExchangePriceStoring,
            excluding excludedAsset: ChainAssetId? = nil
        ) -> Total {
            guard !fees.isEmpty, fees.count == chains.count else {
                return .unavailable
            }

            var amounts: [ChainAssetId: Balance] = [:]
            var assets: [ChainAssetId: AssetBalanceDisplayInfo] = [:]

            for (fee, chain) in zip(fees, chains) {
                for (id, amount) in fee.groupedAmountByAsset() where amount > 0 && id != excludedAsset {
                    guard id.chainId == chain.chainId, let asset = chain.chainAsset(for: id.assetId) else {
                        return .unavailable
                    }

                    assets[id] = asset.assetDisplayInfo
                    amounts[id, default: 0] += amount
                }
            }

            let currencyId = priceStore.getCurrencyId()
            var total: Decimal = 0

            for (id, amount) in amounts {
                guard
                    let asset = assets[id],
                    let value = Decimal.fromSubstrateAmount(amount, precision: asset.assetPrecision),
                    value > 0 else {
                    return .unavailable
                }

                guard
                    let price = priceStore.fetchPrice(for: id),
                    price.currencyId == currencyId,
                    let rate = price.decimalRate, rate > 0 else {
                    return amounts.count == 1 ? .token(value, asset) : .unavailable
                }

                total += value * rate
            }

            return .fiat(total, currencyId: currencyId)
        }
    }
}
