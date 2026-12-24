import Foundation
import NovaAuth
import Operation_iOS
import NovaModuleSeam

@ModuleSeam
protocol ExchangerOrderRegistering: AnyObject {
    func register(_ record: SwapHistoryRecord)
}

protocol ExchangerOrderTracking: ExchangerOrderRegistering {
    var lostConnectionOrders: Observable<Set<UUID>> { get }

    func activate()
    func createOrderStatusWrapper(
        for recordId: UUID,
        orderId: String,
        intent: NovaAuthDemandIntent
    ) -> CompoundOperationWrapper<ExchangerOrderStatus>
    func isAwaitingDeposit(for recordId: UUID, orderId: String) -> Bool
    func observe(_ recordId: UUID, by owner: AnyObject)
    func stopObserving(by owner: AnyObject)
}

protocol ExchangerOrderSettling: AnyObject {
    func settle(_ recordId: UUID)
}

protocol SwapHistoryStoreProtocol {
    func createSaveWrapper(for record: SwapHistoryRecord) -> CompoundOperationWrapper<Void>

    func createAttachOrderWrapper(for record: SwapHistoryRecord) -> CompoundOperationWrapper<Void>

    func createRunSaveWrapper(
        for record: SwapHistoryRecord,
        measuredAmountIn: Balance?
    ) -> CompoundOperationWrapper<Void>

    func createSpentAmountSaveWrapper(for recordId: UUID, amountIn: Balance) -> CompoundOperationWrapper<Void>

    func createDepositSaveWrapper(
        for recordId: UUID,
        phase: ExchangerLocalPhase,
        txHash: String?
    ) -> CompoundOperationWrapper<Void>

    func createTrackedStateSaveWrapper(
        for recordId: UUID,
        tracked: ExchangerOrderTrackedState
    ) -> CompoundOperationWrapper<Bool>

    func createFinalHandledSaveWrapper(for recordId: UUID, at date: Date) -> CompoundOperationWrapper<Bool>

    func createUnsettledRecordsWrapper() -> CompoundOperationWrapper<[SwapHistoryRecord]>

    func createRecordWrapper(for localId: UUID) -> CompoundOperationWrapper<SwapHistoryRecord?>

    func createRecordDeleteWrapper(for localId: UUID) -> CompoundOperationWrapper<Void>

    func createWalletRecordsDeleteWrapper(for metaIds: Set<MetaAccountModel.Id>) -> CompoundOperationWrapper<Void>
}

extension ExchangerOrderRegisteringSeam: ExchangerOrderRegisteringForwarding {}
