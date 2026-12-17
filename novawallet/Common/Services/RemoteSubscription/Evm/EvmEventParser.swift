import Foundation
import BigInt
import Web3Core
import SubstrateSdk

struct ERC20TransferEvent {
    static let tokenType = "ERC20"
    static let name = "Transfer"

    let contract: AccountId
    let sender: AccountAddress
    let receiver: AccountAddress
    let amount: BigUInt
}

final class EvmEventParser {
    func parseERC20Transfer(from event: EventLog) -> ERC20TransferEvent? {
        parseTransfer(contract: event.address.addressData, topics: event.topics, data: event.data)
    }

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
                log.data.utf8.count == 66,
                log.data.hasPrefix("0x"),
                let data = try? Data(hexString: log.data) else {
                return nil
            }

            return parseTransfer(contract: contract, topics: topics, data: data)
        }
    }

    func confirms(
        _ transfer: ERC20TransferEvent,
        in receipt: EthereumTransactionReceipt,
        for account: AccountId
    ) -> Bool {
        guard receipt.isSuccess == true, let transfers = transfers(in: receipt) else {
            return false
        }

        // History has one token row per hash. Only the draft identifies the intended payee.
        let outgoing = transfers.filter { (try? $0.sender.toEthereumAccountId()) == account }

        return outgoing.count <= 1 && transfers.creditedAmount(
            contract: transfer.contract.toHex(includePrefix: true),
            sender: transfer.sender,
            receiver: transfer.receiver
        ) == transfer.amount
    }

    private func parseTransfer(contract: AccountId, topics: [Data], data: Data) -> ERC20TransferEvent? {
        guard
            topics.count == 3,
            topics[0] == ERC20TransferEvent.topic,
            topics.dropFirst().allSatisfy({ $0.count == 32 && $0.prefix(12).allSatisfy { $0 == 0 } }),
            data.count == 32 else {
            return nil
        }

        let (optSender, _) = ABIDecoder.decodeSingleType(type: .address, data: topics[1])
        let (optReceiver, _) = ABIDecoder.decodeSingleType(type: .address, data: topics[2])
        let (optAmount, _) = ABIDecoder.decodeSingleType(type: .uint(bits: 256), data: data)

        guard
            let sender = try? (optSender as? EthereumAddress)?.addressData.toAddress(using: .ethereum),
            let receiver = try? (optReceiver as? EthereumAddress)?.addressData.toAddress(using: .ethereum),
            let amount = optAmount as? BigUInt else {
            return nil
        }

        return .init(contract: contract, sender: sender, receiver: receiver, amount: amount)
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
