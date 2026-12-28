import Foundation

extension FeeIndexedExtrinsicResult {
    func convertToTotalFee() -> FeeExtrinsicResult {
        do {
            let fees = try results.map { try $0.result.get() }
            let totalFee = ExtrinsicFee(
                amount: fees.reduce(0) { $0 + $1.amount },
                payer: fees.last?.payer,
                originAccountId: ExtrinsicFee.commonOriginAccountId(for: fees),
                weight: fees.reduce(.zero) { $0 + $1.weight }
            )

            return .success(totalFee)
        } catch {
            return .failure(error)
        }
    }
}
