import Foundation
import BigInt

enum ExchangerAmountRounding {
    case floor
    case ceiling
}

struct ExchangerAmount: Equatable {
    let units: BigUInt
    let scale: Int

    init(units: BigUInt, scale: Int) {
        var normalizedUnits = units
        var normalizedScale = scale

        while normalizedScale > 0, normalizedUnits % 10 == 0 {
            normalizedUnits /= 10
            normalizedScale -= 1
        }

        self.units = normalizedUnits
        self.scale = normalizedScale
    }

    init?(text: String) {
        guard
            text.utf8.count <= ExchangerAmountFormatter.maxTextLength,
            let shape = try? BittensorApiDecimal.Shape(text),
            !shape.isNegative else {
            return nil
        }

        self.init(units: shape.magnitude, scale: shape.fractionDigitCount)
    }

    var integerDigitCount: Int {
        String(units / BigUInt(10).power(scale)).count
    }

    var stringValue: String {
        let digits = String(units)

        guard scale > 0 else {
            return digits
        }

        let padded = String(repeating: "0", count: max(0, scale + 1 - digits.count)) + digits
        let pointIndex = padded.index(padded.endIndex, offsetBy: -scale)

        return String(padded[..<pointIndex]) + "." + String(padded[pointIndex...])
    }

    func balance(precision: UInt16, rounding: ExchangerAmountRounding) -> Balance {
        let target = Int(precision)

        guard scale > target else {
            return units * BigUInt(10).power(target - scale)
        }

        let (quotient, remainder) = units.quotientAndRemainder(dividingBy: BigUInt(10).power(scale - target))

        return rounding == .ceiling && remainder > 0 ? quotient + 1 : quotient
    }
}

extension ExchangerAmount: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()

        guard let amount = ExchangerAmount(text: try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Amount outside the grammar")
        }

        self = amount
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(stringValue)
    }
}

enum ExchangerAmountFormatter {
    static let maxFractionDigits = 8
    static let maxIntegerDigits = 15
    static let maxTextLength = 128

    static func gridDigits(for precision: UInt16) -> Int {
        min(Int(precision), maxFractionDigits)
    }

    static func roundedDownToGrid(_ balance: Balance, precision: UInt16) -> Balance {
        let step = BigUInt(10).power(Int(precision) - gridDigits(for: precision))

        return balance / step * step
    }

    static func roundedUpToGrid(_ balance: Balance, precision: UInt16) -> Balance {
        let step = BigUInt(10).power(Int(precision) - gridDigits(for: precision))
        let (quotient, remainder) = balance.quotientAndRemainder(dividingBy: step)

        return remainder > 0 ? (quotient + 1) * step : balance
    }

    static func requestAmount(for balance: Balance, precision: UInt16) throws -> ExchangerAmount {
        let digits = gridDigits(for: precision)
        let units = balance / BigUInt(10).power(Int(precision) - digits)
        let amount = ExchangerAmount(units: units, scale: digits)

        guard units > 0, amount.integerDigitCount <= maxIntegerDigits else {
            throw ExchangerApiError.amountOffGrid
        }

        return amount
    }
}
