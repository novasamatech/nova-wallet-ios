import Foundation
import BigInt
import Web3Core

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

    func parseTransfer(contract: AccountId, topics: [Data], data: Data) -> ERC20TransferEvent? {
        guard
            topics.count == 3,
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
