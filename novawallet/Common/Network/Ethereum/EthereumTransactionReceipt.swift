import Foundation
import BigInt
import SubstrateSdk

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

extension EvmEventParser {
    func transfers(in receipt: EthereumTransactionReceipt) -> [ERC20TransferEvent]? {
        receipt.logs?.compactMap { log in
            guard
                log.removed != true,
                log.transactionHash.map({ $0.lowercased() == receipt.transactionHash.lowercased() }) ?? true,
                log.blockHash.map({ $0.lowercased() == receipt.blockHash.lowercased() }) ?? true,
                let contract = try? log.address.toEthereumAccountId(),
                log.topics.count == 3,
                log.topics.allSatisfy({ $0.utf8.count == 66 && $0.hasPrefix("0x") }),
                let topics = try? log.topics.map({ try Data(hexString: $0) }),
                topics[0] == ERC20TransferEvent.topic,
                log.data.utf8.count == 66,
                log.data.hasPrefix("0x"),
                let data = try? Data(hexString: log.data) else {
                return nil
            }

            return parseTransfer(contract: contract, topics: topics, data: data)
        }
    }

    func subscriptionStatus(
        for transfer: ERC20TransferEvent,
        in receipt: EthereumTransactionReceipt?,
        account: AccountId,
        isSubscribed: (AccountId) -> Bool
    ) -> TransactionHistoryItem.Status? {
        let isOutgoing = (try? transfer.sender.toEthereumAccountId()) == account

        guard let receipt else {
            let isIncoming = (try? transfer.receiver.toEthereumAccountId()) == account
            return isIncoming && !isOutgoing ? .pending : nil
        }

        guard receipt.isSuccess == true, let transfers = transfers(in: receipt) else {
            return nil
        }

        // History has one token row per hash. Only the draft identifies the intended payee.
        let outgoing = transfers.filter {
            isSubscribed($0.contract) && (try? $0.sender.toEthereumAccountId()) == account
        }

        guard outgoing.isEmpty || (isOutgoing && outgoing.count == 1) else {
            return nil
        }

        return transfers.creditedAmount(
            contract: transfer.contract.toHex(includePrefix: true),
            sender: transfer.sender,
            receiver: transfer.receiver
        ) == transfer.amount ? .success : nil
    }
}

extension Array where Element == ERC20TransferEvent {
    func creditedAmount(contract: AccountAddress, sender: AccountAddress, receiver: AccountAddress) -> BigUInt? {
        guard
            let contractId = try? contract.toEthereumAccountId(),
            let senderId = try? sender.toEthereumAccountId(),
            let receiverId = try? receiver.toEthereumAccountId() else {
            return nil
        }

        let matches = filter {
            $0.contract == contractId &&
                (try? $0.sender.toEthereumAccountId()) == senderId &&
                (try? $0.receiver.toEthereumAccountId()) == receiverId
        }

        return matches.count == 1 ? matches.first?.amount : nil
    }
}
