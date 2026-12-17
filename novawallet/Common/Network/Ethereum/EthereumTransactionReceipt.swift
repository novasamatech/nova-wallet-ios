import Foundation
import BigInt

struct EthereumTransactionReceipt: Codable, Equatable {
    let blockHash: String
    let transactionHash: String
    let effectiveGasPrice: String
    let gasUsed: String
    let status: String?
    let blockNumber: String?
    var logs: [Log]?

    var isSuccess: Bool? {
        switch status {
        case "0x1": true
        case "0x0": false
        default: nil
        }
    }

    func validated(for expectedHash: String) -> Self? {
        guard
            Self.isHash(transactionHash),
            transactionHash.lowercased() == expectedHash.lowercased(),
            Self.isHash(blockHash),
            blockHash.dropFirst(2).contains(where: { $0 != "0" }),
            isSuccess != nil else {
            return nil
        }

        return self
    }

    private static func isHash(_ value: String) -> Bool {
        value.utf8.count == 66 && value.lowercased().hasPrefix("0x") &&
            value.dropFirst(2).allSatisfy { $0.isASCII && $0.isHexDigit }
    }

    var fee: BigUInt? {
        guard
            let gasPriceValue = BigUInt.fromHexString(effectiveGasPrice),
            let gasUsedValue = BigUInt.fromHexString(gasUsed) else {
            return nil
        }

        return gasPriceValue * gasUsedValue
    }

    var blockNumberValue: UInt64? {
        blockNumber.flatMap { BigUInt.fromHexString($0) }.flatMap { UInt64(exactly: $0) }
    }
}

extension EthereumTransactionReceipt {
    var localStatus: TransactionHistoryItem.Status {
        if let success = isSuccess {
            return success ? .success : .failed
        } else {
            return .pending
        }
    }
}

extension EthereumTransactionReceipt {
    struct Log: Codable, Equatable {
        let address: String
        let topics: [String]
        let data: String
        let removed: Bool?
        let transactionHash: String?
        let blockHash: String?
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        blockHash = try container.decode(String.self, forKey: .blockHash)
        transactionHash = try container.decode(String.self, forKey: .transactionHash)
        effectiveGasPrice = try container.decode(String.self, forKey: .effectiveGasPrice)
        gasUsed = try container.decode(String.self, forKey: .gasUsed)
        status = try container.decodeIfPresent(String.self, forKey: .status)
        blockNumber = try container.decodeIfPresent(String.self, forKey: .blockNumber)
        logs = try? container.decode([Log].self, forKey: .logs)
    }
}
