import Foundation

extension NSPredicate {
    static var unsettledExchangerOrders: NSPredicate {
        NSPredicate(
            format: "%K != nil AND %K == nil",
            #keyPath(CDSwapHistoryRecord.orderId),
            #keyPath(CDSwapHistoryRecord.finalHandledAt)
        )
    }

    static func swapHistoryRecord(for localId: UUID) -> NSPredicate {
        NSPredicate(format: "%K == %@", #keyPath(CDSwapHistoryRecord.localId), localId.uuidString)
    }

    static func swapHistoryRecords(for metaId: MetaAccountModel.Id) -> NSPredicate {
        NSPredicate(format: "%K == %@", #keyPath(CDSwapHistoryRecord.metaId), metaId)
    }

    static func swapHistoryRecords(for metaIds: Set<MetaAccountModel.Id>) -> NSPredicate {
        NSPredicate(format: "%K IN %@", #keyPath(CDSwapHistoryRecord.metaId), Array(metaIds))
    }
}
