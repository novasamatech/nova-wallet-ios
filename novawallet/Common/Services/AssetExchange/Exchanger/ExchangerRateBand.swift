import Foundation
import BigInt

struct ExchangerRateBand: Equatable {
    struct Amounts: Equatable {
        let pay: Balance
        let receive: Balance
    }

    static let standard = ExchangerRateBand(tolerance: BigRational(numerator: 1, denominator: 100))

    let tolerance: BigRational

    func contains(_ fresh: Amounts, reviewed: Amounts) -> Bool {
        guard
            fresh.pay > 0, fresh.receive > 0, reviewed.pay > 0, reviewed.receive > 0,
            tolerance.denominator > 0,
            let minimumShare = BigUInt(1).sub(rational: tolerance) else {
            return false
        }

        return fresh.receive * reviewed.pay * minimumShare.denominator >=
            minimumShare.numerator * reviewed.receive * fresh.pay
    }
}
