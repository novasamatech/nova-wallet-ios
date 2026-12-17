import Foundation
import SubstrateSdk
import BigInt

struct DAppEthereumTransaction {
    let from: AccountAddress
    let recipient: AccountAddress
    let chainId: BigUInt
    let nonce: BigUInt?
    let value: BigUInt?
    let data: Data?
    let gasLimit: BigUInt?
    let pricing: EvmTransactionPricing?
    let requiresLegacy: Bool
    private let requiresDynamic: Bool

    init(json: JSON, chainId: String, forcesLegacy: Bool) throws {
        guard let fields = json.dictValue, fields.keys.allSatisfy(Constants.allowedFields.contains) else {
            throw TransactionError.extrinsicBadField(name: "root")
        }

        guard let chain = BigUInt.fromHexString(chainId), chain > 0 else {
            throw TransactionError.extrinsicBadField(name: "chainId")
        }

        if let requested = try Self.quantity("chainId", in: json), requested != chain {
            throw TransactionError.extrinsicBadField(name: "chainId")
        }

        self.chainId = chain
        from = try Self.address("from", in: json)
        recipient = try Self.address("to", in: json)
        data = try Self.callData(in: json)
        nonce = try Self.quantity("nonce", in: json, bits: 64)
        value = try Self.quantity("value", in: json)
        gasLimit = try Self.limit(in: json)
        pricing = try Self.pricing(in: json)

        let type = try Self.quantity("type", in: json)
        requiresLegacy = forcesLegacy || type == 0
        requiresDynamic = type == 2 || json.accessList != nil

        guard type == nil || type == 0 || type == 2, !(requiresDynamic && requiresLegacy) else {
            throw TransactionError.extrinsicBadField(name: "type")
        }

        switch pricing {
        case .legacy where requiresDynamic, .eip1559 where requiresLegacy:
            throw TransactionError.extrinsicBadField(name: "type")
        default:
            break
        }

        if let accessList = json.accessList, accessList.arrayValue?.isEmpty != true {
            throw TransactionError.extrinsicBadField(name: "accessList")
        }
    }

    var builderClosure: EvmTransactionBuilderClosure {
        { builder in
            var currentBuilder = builder.toAddress(recipient)

            if let data {
                currentBuilder = currentBuilder.usingTransactionData(data)
            }

            if let value {
                currentBuilder = currentBuilder.sendingValue(value)
            }

            return currentBuilder
        }
    }

    func resolveFee(using automatic: EvmFeeModel) throws -> EvmFeeModel {
        guard automatic.fee > 0, automatic.reserve >= automatic.fee else {
            throw CommonError.dataCorruption
        }

        let limit = gasLimit ?? automatic.gasLimit

        guard limit >= automatic.gasLimit, limit.bitWidth <= 64 else {
            throw TransactionError.extrinsicBadField(name: "gas")
        }

        switch pricing {
        case let .legacy(price):
            if let baseFee = automatic.eip1559?.baseFee, price < baseFee {
                throw TransactionError.extrinsicBadField(name: "gasPrice")
            }

            return EvmFeeModel(gasLimit: limit, defaultGasPrice: price, eip1559: nil)
        case let .eip1559(fees):
            guard let baseFee = automatic.eip1559?.baseFee, fees.maxFeePerGas >= baseFee else {
                throw TransactionError.extrinsicBadField(name: "maxFeePerGas")
            }

            let price = EvmEip1559Fee(baseFee: baseFee, fees: fees)
            return EvmFeeModel(gasLimit: limit, defaultGasPrice: automatic.defaultGasPrice, eip1559: price)
        case .none:
            guard !requiresDynamic || automatic.eip1559 != nil else {
                throw TransactionError.extrinsicBadField(name: "type")
            }

            return EvmFeeModel(
                gasLimit: limit,
                defaultGasPrice: automatic.defaultGasPrice,
                eip1559: automatic.eip1559
            )
        }
    }

    func details(for price: EvmTransactionPrice) -> JSON {
        var fields: [String: JSON] = [
            "from": .stringValue(from),
            "to": .stringValue(recipient),
            "gas": .stringValue(price.gasLimit.toHexString()),
            "chainId": .stringValue(chainId.toHexString())
        ]

        fields["data"] = data.map { .stringValue($0.toHex(includePrefix: true)) }
        fields["nonce"] = nonce.map { .stringValue($0.toHexString()) }
        fields["value"] = value.map { .stringValue($0.toHexString()) }

        switch price.pricing {
        case let .legacy(gasPrice):
            fields["type"] = .stringValue("0x0")
            fields["gasPrice"] = .stringValue(gasPrice.toHexString())
        case let .eip1559(fees):
            fields["type"] = .stringValue("0x2")
            fields["maxFeePerGas"] = .stringValue(fees.maxFeePerGas.toHexString())
            fields["maxPriorityFeePerGas"] = .stringValue(fees.maxPriorityFeePerGas.toHexString())
            fields["accessList"] = .arrayValue([])
        }

        return .dictionaryValue(fields)
    }
}

private extension DAppEthereumTransaction {
    typealias TransactionError = DAppOperationConfirmInteractorError

    enum Constants {
        static let allowedFields: Set<String> = [
            "from", "to", "chainId", "data", "input", "value", "nonce", "type", "gas", "gasLimit",
            "gasPrice", "maxFeePerGas", "maxPriorityFeePerGas", "accessList"
        ]
    }

    static func address(_ key: String, in json: JSON) throws -> AccountAddress {
        guard let address = json[key]?.stringValue, address.hasPrefix("0x"),
              address.utf8.count == 42, address.dropFirst(2).allSatisfy(\.isHexDigit) else {
            throw TransactionError.extrinsicBadField(name: key)
        }

        return address
    }

    static func callData(in json: JSON) throws -> Data? {
        func decode(_ field: String) throws -> Data? {
            guard let value = json[field] else {
                return nil
            }

            guard let hex = value.stringValue, hex.hasPrefix("0x"), hex.utf8.count.isMultiple(of: 2),
                  hex.dropFirst(2).allSatisfy(\.isHexDigit), let bytes = try? Data(hexString: hex) else {
                throw TransactionError.extrinsicBadField(name: field)
            }

            return bytes
        }

        let data = try decode("data")
        let input = try decode("input")

        guard data == nil || input == nil || data == input else {
            throw TransactionError.extrinsicBadField(name: "input")
        }

        return data ?? input
    }

    static func quantity(_ key: String, in json: JSON, bits: Int = 256) throws -> BigUInt? {
        guard let field = json[key] else {
            return nil
        }

        if let number = field.unsignedIntValue {
            return BigUInt(number)
        }

        guard let string = field.stringValue, string.utf8.count <= 78 else {
            throw TransactionError.extrinsicBadField(name: key)
        }

        let isHex = string.hasPrefix("0x")
        guard isHex || key == "chainId" || key == "type" else {
            throw TransactionError.extrinsicBadField(name: key)
        }

        let digits = isHex ? String(string.dropFirst(2)) : string

        guard !digits.isEmpty, digits.allSatisfy(\.isHexDigit),
              let number = BigUInt(digits, radix: isHex ? 16 : 10), number.bitWidth <= bits else {
            throw TransactionError.extrinsicBadField(name: key)
        }

        return number
    }

    static func limit(in json: JSON) throws -> BigUInt? {
        let gas = try quantity("gas", in: json, bits: 64)
        let limit = try quantity("gasLimit", in: json, bits: 64)

        guard gas != 0, limit != 0, gas == nil || limit == nil || gas == limit else {
            throw TransactionError.extrinsicBadField(name: "gas")
        }

        return gas ?? limit
    }

    static func pricing(in json: JSON) throws -> EvmTransactionPricing? {
        let gasPrice = try quantity("gasPrice", in: json)
        let cap = try quantity("maxFeePerGas", in: json)
        let tip = try quantity("maxPriorityFeePerGas", in: json)

        if let gasPrice {
            guard gasPrice > 0, cap == nil, tip == nil else {
                throw TransactionError.extrinsicBadField(name: "gasPrice")
            }

            return .legacy(gasPrice)
        }

        guard cap != nil || tip != nil else {
            return nil
        }

        guard let cap, cap > 0, let tip, tip <= cap else {
            throw TransactionError.extrinsicBadField(name: "maxFeePerGas")
        }

        return .eip1559(EvmEip1559Fees(maxFeePerGas: cap, maxPriorityFeePerGas: tip))
    }
}
