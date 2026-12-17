import Foundation
import Operation_iOS
import CoreData

final class TransactionHistoryResolutionMapper {
    struct Model: Identifiable {
        let identifier: String
        let outcome: TransactionTrackingOutcome
    }

    let chain: ChainModel?

    init(chain: ChainModel?) {
        self.chain = chain
    }

    var entityIdentifierFieldName: String { #keyPath(CDTransactionItem.identifier) }

    typealias DataProviderModel = Model
    typealias CoreDataEntity = CDTransactionItem
}

extension TransactionHistoryResolutionMapper: CoreDataMapperProtocol {
    func populate(
        entity: CoreDataEntity,
        from model: DataProviderModel,
        using context: NSManagedObjectContext
    ) throws {
        // A row deleted after the fetch is never recreated half-filled.
        guard !entity.isInserted else {
            context.delete(entity)
            return
        }

        let storedStatus = TransactionHistoryItem.Status(rawValue: entity.status) ?? .pending

        if case .dropped = model.outcome, storedStatus != .pending || entity.blockNumber != nil {
            return
        }

        let resolution = Self.resolution(for: model.outcome)
        var status = resolution.status

        if case let .included(inclusion) = model.outcome, entity.isERC20Transfer {
            if let amount = creditedAmount(for: entity, inclusion: inclusion) {
                entity.amountInPlank = amount
            } else {
                status = .pending
            }
        }

        let repairsDrop = storedStatus == .failed && entity.blockNumber == nil && entity.fee == "0"

        guard repairsDrop || !TransactionHistoryStatusRank.isDowngrade(from: storedStatus, to: status) else {
            return
        }

        entity.status = status.rawValue

        if let fee = resolution.fee {
            entity.fee = fee
        }

        if let blockNumber = resolution.blockNumber {
            entity.blockNumber = NSNumber(value: blockNumber)
        }
    }

    func transform(entity _: CoreDataEntity) throws -> DataProviderModel {
        throw CommonError.dataCorruption
    }
}

private extension TransactionHistoryResolutionMapper {
    func creditedAmount(for entity: CDTransactionItem, inclusion: TransactionInclusion) -> String? {
        guard
            let contract = chain?.asset(for: UInt32(bitPattern: entity.assetId))?.evmContractAddress,
            let sender = entity.sender,
            let receiver = entity.receiver else {
            return nil
        }

        return inclusion.transfers?.creditedAmount(
            contract: contract,
            sender: sender,
            receiver: receiver
        ).map { String($0) }
    }

    static func resolution(
        for outcome: TransactionTrackingOutcome
    ) -> (status: TransactionHistoryItem.Status, fee: String?, blockNumber: UInt64?) {
        switch outcome {
        case let .included(inclusion):
            (.success, inclusion.actualFee.map { String($0) }, inclusion.blockNumber)
        case let .includedFailed(inclusion, _):
            (.failed, inclusion.actualFee.map { String($0) }, inclusion.blockNumber)
        case .dropped:
            (.failed, "0", nil)
        }
    }
}
