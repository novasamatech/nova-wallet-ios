import Foundation

extension AssetExchangeOperationFee {
    init(extrinsicFee: ExtrinsicFeeProtocol, feeAsset: ChainAssetId) {
        submissionFee = .init(
            amountWithAsset: .init(
                amount: extrinsicFee.amount,
                asset: feeAsset
            ),
            payer: extrinsicFee.payer,
            weight: extrinsicFee.weight
        )

        postSubmissionFee = .init(paidByAccount: [], paidFromAmount: [])
    }
}
