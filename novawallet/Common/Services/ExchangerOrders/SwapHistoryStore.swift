import Foundation
import Operation_iOS
import CoreData
import Keystore_iOS

final class SwapHistoryStore {
    private let storageFacade: StorageFacadeProtocol
    private let orderKeys: ExchangerOrderKeyStore
    private let recordRepository: CoreDataRepository<SwapHistoryRecord, CDSwapHistoryRecord>

    init(
        storageFacade: StorageFacadeProtocol,
        keystore: KeystoreProtocol = Keychain(),
        settings: SettingsManagerProtocol = SettingsManager.shared
    ) {
        self.storageFacade = storageFacade
        orderKeys = ExchangerOrderKeyStore(keystore: keystore, settings: settings)

        recordRepository = storageFacade.createRepository(mapper: AnyCoreDataMapper(SwapHistoryRecordMapper()))
    }
}

extension SwapHistoryStore: SwapHistoryStoreProtocol {
    func createSaveWrapper(for record: SwapHistoryRecord) -> CompoundOperationWrapper<Void> {
        let wrapper = CompoundOperationWrapper(targetOperation: recordRepository.saveOperation({ [record] }, { [] }))
        return cleaningUpOnFailure(wrapper, for: record)
    }

    func createAttachOrderWrapper(for record: SwapHistoryRecord) -> CompoundOperationWrapper<Void> {
        let wrapper = createPatchWrapper(for: record.localId, write: .attachOrder(record))
        return cleaningUpOnFailure(wrapper, for: record)
    }

    func createRunSaveWrapper(
        for record: SwapHistoryRecord,
        measuredAmountIn: Balance?
    ) -> CompoundOperationWrapper<Void> {
        createPatchWrapper(for: record.localId, write: .run(record, measuredAmountIn: measuredAmountIn))
    }

    func createSpentAmountSaveWrapper(for recordId: UUID, amountIn: Balance) -> CompoundOperationWrapper<Void> {
        createPatchWrapper(for: recordId, write: .spentAmount(amountIn))
    }

    func createDepositSaveWrapper(
        for recordId: UUID,
        phase: ExchangerLocalPhase,
        txHash: String?
    ) -> CompoundOperationWrapper<Void> {
        createPatchWrapper(for: recordId, write: .deposit(phase: phase, txHash: txHash))
    }

    func createTrackedStateSaveWrapper(
        for recordId: UUID,
        tracked: ExchangerOrderTrackedState
    ) -> CompoundOperationWrapper<Bool> {
        let mapper = SwapHistoryPatchMapper()

        return createPatchWrapper(for: recordId, write: .tracked(tracked), mapper: mapper).mapped { mapper.didWrite }
    }

    func createFinalHandledSaveWrapper(for recordId: UUID, at date: Date) -> CompoundOperationWrapper<Bool> {
        let mapper = SwapHistoryPatchMapper()

        return createPatchWrapper(for: recordId, write: .finalHandled(date), mapper: mapper).mapped { mapper.didWrite }
    }

    func createUnsettledRecordsWrapper() -> CompoundOperationWrapper<[SwapHistoryRecord]> {
        let repository = storageFacade.createRepository(
            filter: .unsettledExchangerOrders,
            sortDescriptors: [],
            mapper: AnyCoreDataMapper(SwapHistoryRecordMapper())
        )

        return CompoundOperationWrapper(targetOperation: repository.fetchAllOperation(with: RepositoryFetchOptions()))
            .mapped { [orderKeys] records in
                orderKeys.retryPendingRemovals()
                return records
            }
    }

    func createRecordWrapper(for localId: UUID) -> CompoundOperationWrapper<SwapHistoryRecord?> {
        let fetchOperation = recordRepository.fetchOperation(
            by: { localId.uuidString },
            options: RepositoryFetchOptions()
        )

        return CompoundOperationWrapper(targetOperation: fetchOperation)
    }

    func createRecordDeleteWrapper(for localId: UUID) -> CompoundOperationWrapper<Void> {
        createDeleteWrapper(for: .swapHistoryRecord(for: localId))
    }

    func createWalletRecordsDeleteWrapper(for metaIds: Set<MetaAccountModel.Id>) -> CompoundOperationWrapper<Void> {
        createDeleteWrapper(for: .swapHistoryRecords(for: metaIds))
    }
}

private extension SwapHistoryStore {
    func cleaningUpOnFailure(
        _ wrapper: CompoundOperationWrapper<Void>,
        for record: SwapHistoryRecord
    ) -> CompoundOperationWrapper<Void> {
        guard let orderId = record.order?.orderId else {
            return wrapper
        }

        let resultOperation = ClosureOperation<Void> { [orderKeys] in
            do {
                try wrapper.targetOperation.extractNoCancellableResultData()
            } catch {
                orderKeys.removeKeys(for: [orderId])
                throw error
            }
        }

        resultOperation.addDependency(wrapper.targetOperation)

        return wrapper.insertingTail(operation: resultOperation)
    }

    func createDeleteWrapper(for filter: NSPredicate) -> CompoundOperationWrapper<Void> {
        let mapper = SwapHistoryDeletionMapper()
        let repository = storageFacade.createRepository(
            filter: filter,
            sortDescriptors: [],
            mapper: AnyCoreDataMapper(mapper)
        )
        let fetchOperation = repository.fetchAllOperation(with: RepositoryFetchOptions())
        let deleteOperation = repository.saveOperation({
            try fetchOperation.extractNoCancellableResultData()
        }, { [] })

        deleteOperation.addDependency(fetchOperation)

        return CompoundOperationWrapper(targetOperation: deleteOperation, dependencies: [fetchOperation])
            .mapped { [orderKeys] _ in orderKeys.removeKeys(for: mapper.deletedOrderIds) }
    }

    func createPatchWrapper(
        for recordId: UUID,
        write: SwapHistoryPatchMapper.Write,
        mapper: SwapHistoryPatchMapper = SwapHistoryPatchMapper()
    ) -> CompoundOperationWrapper<Void> {
        let repository = storageFacade.createRepository(mapper: AnyCoreDataMapper(mapper))

        let patch = SwapHistoryPatchMapper.Model(identifier: recordId.uuidString, write: write)

        return CompoundOperationWrapper(targetOperation: repository.saveOperation({ [patch] }, { [] }))
    }
}

private final class SwapHistoryDeletionMapper: CoreDataMapperProtocol {
    struct Model: Identifiable {
        let identifier: String
    }

    private(set) var deletedOrderIds: [String] = []

    var entityIdentifierFieldName: String { #keyPath(CDSwapHistoryRecord.localId) }

    func transform(entity: CDSwapHistoryRecord) throws -> Model {
        guard let identifier = entity.localId else {
            throw CommonError.dataCorruption
        }

        return Model(identifier: identifier)
    }

    func populate(entity: CDSwapHistoryRecord, from _: Model, using context: NSManagedObjectContext) throws {
        // A mixed swap can attach its order between the initial fetch and this delete.
        if let orderId = entity.orderId {
            deletedOrderIds.append(orderId)
        }

        context.delete(entity)
    }
}

private final class SwapHistoryPatchMapper {
    enum Write {
        case run(SwapHistoryRecord, measuredAmountIn: Balance?)
        case attachOrder(SwapHistoryRecord)
        case spentAmount(Balance)
        case deposit(phase: ExchangerLocalPhase, txHash: String?)
        case tracked(ExchangerOrderTrackedState)
        case finalHandled(Date)
    }

    struct Model: Identifiable {
        let identifier: String
        let write: Write
    }

    private let mutex = NSLock()
    private var hasWritten = false

    var didWrite: Bool {
        mutex.lock()
        defer { mutex.unlock() }

        return hasWritten
    }

    var entityIdentifierFieldName: String { #keyPath(CDSwapHistoryRecord.localId) }

    typealias DataProviderModel = Model
    typealias CoreDataEntity = CDSwapHistoryRecord
}

extension SwapHistoryPatchMapper: CoreDataMapperProtocol {
    func populate(entity: CoreDataEntity, from model: DataProviderModel, using context: NSManagedObjectContext) throws {
        if case let .run(record, measuredAmountIn) = model.write {
            try populateRun(entity: entity, from: record, measuredAmountIn: measuredAmountIn, using: context)
            return
        }

        guard !entity.isInserted else {
            try dropMissingRow(entity, for: model.write, using: context)
            return
        }

        switch model.write {
        case .run:
            break
        case let .attachOrder(record):
            try populateAttachedOrder(entity: entity, from: record)
        case let .spentAmount(amountIn):
            entity.amountIn = String(amountIn)
        case let .deposit(phase, txHash):
            populateDeposit(entity: entity, phase: phase, txHash: txHash)
        case let .tracked(tracked):
            markWritten()
            try populateTracked(entity: entity, from: tracked)
        case let .finalHandled(date):
            populateFinalHandled(entity: entity, at: date)
        }
    }

    func transform(entity _: CoreDataEntity) throws -> DataProviderModel {
        throw CommonError.dataCorruption
    }
}

private extension SwapHistoryPatchMapper {
    func dropMissingRow(_ entity: CoreDataEntity, for write: Write, using context: NSManagedObjectContext) throws {
        context.delete(entity)

        if case .attachOrder = write {
            throw CommonError.dataCorruption
        }
    }

    func populateAttachedOrder(entity: CoreDataEntity, from record: SwapHistoryRecord) throws {
        entity.amountOutEstimate = String(record.amountOutEstimate)
        entity.analyticsAmountBucket = record.analyticsAmountBucket

        if let order = record.order {
            try SwapHistoryRecordMapper.apply(order, to: entity)
        }
    }

    func populateDeposit(entity: CoreDataEntity, phase: ExchangerLocalPhase, txHash: String?) {
        guard entity.orderId != nil else {
            return
        }

        entity.localPhase = phase.rawValue
        entity.depositTxHash = txHash
    }

    func populateFinalHandled(entity: CoreDataEntity, at date: Date) {
        guard entity.orderId != nil, entity.finalHandledAt == nil else {
            return
        }

        entity.finalHandledAt = date
        markWritten()
    }

    func populateRun(
        entity: CoreDataEntity,
        from record: SwapHistoryRecord,
        measuredAmountIn: Balance?,
        using context: NSManagedObjectContext
    ) throws {
        guard entity.orderId == nil, entity.status != SwapHistoryStatus.completed.rawValue else {
            // Order attachment can race first-step progress. The run snapshot may still contain the quote.
            if entity.orderId != nil, let measuredAmountIn {
                entity.amountIn = String(measuredAmountIn)
            }

            try mergeCompletedStepTxHashes(into: entity, from: record)
            return
        }

        guard try hasWallet(record.metaId, in: context) else {
            context.delete(entity)
            return
        }

        let storedStatus = entity.status

        try SwapHistoryRecordMapper().populate(entity: entity, from: record, using: context)

        if let storedStatus, SwapHistoryStatus(rawValue: storedStatus)?.isFinal == true {
            entity.status = storedStatus
        }
    }

    func mergeCompletedStepTxHashes(into entity: CoreDataEntity, from record: SwapHistoryRecord) throws {
        let stored = SwapHistoryRecordMapper.txHashes(of: entity)
        let missing = record.txHashes.filter { $0.kind == nil && !stored.contains($0) }

        guard !missing.isEmpty else {
            return
        }

        entity.txHashes = try JSONEncoder().encode(stored + missing)
    }

    func populateTracked(entity: CoreDataEntity, from tracked: ExchangerOrderTrackedState) throws {
        guard entity.orderId != nil else {
            return
        }

        let storedState = entity.backendState.map(ExchangerOrderState.init(rawValue:))

        guard storedState?.isFinal != true || storedState == tracked.state else {
            return
        }

        try SwapHistoryRecordMapper.apply(tracked, to: entity)

        if entity.status.flatMap(SwapHistoryStatus.init(rawValue:))?.isFinal != true {
            entity.status = SwapHistoryStatus(orderState: tracked.state).rawValue
        }
    }

    func hasWallet(_ metaId: MetaAccountModel.Id, in context: NSManagedObjectContext) throws -> Bool {
        let request: NSFetchRequest<CDMetaAccount> = CDMetaAccount.fetchRequest()
        request.predicate = .metaAccountById(metaId)

        return try context.count(for: request) > 0
    }

    func markWritten() {
        mutex.lock()
        hasWritten = true
        mutex.unlock()
    }
}

private extension SwapHistoryStatus {
    init(orderState: ExchangerOrderState) {
        switch orderState {
        case .awaitingDeposit, .confirming, .exchanging, .unknown, .unrecognized:
            self = .pending
        case .onHold:
            self = .onHold
        case .completed:
            self = .completed
        case .refunded:
            self = .refunded
        case .failed:
            self = .failed
        case .expired:
            self = .expired
        }
    }
}
