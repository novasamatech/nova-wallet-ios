import XCTest
@testable import novawallet
import Keystore_iOS
import Operation_iOS
import CoreData

final class SwapHistoryMigrationTests: XCTestCase {
    private let databaseDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("CoreDataSwapHistory")
    private let databaseName = UUID().uuidString + ".sqlite"
    private let modelDirectory = "UserDataModel.momd"

    private var storeURL: URL {
        databaseDirectory.appendingPathComponent(databaseName)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: databaseDirectory)
        super.tearDown()
    }

    func testMigrationFromVersion22KeepsWalletsAndAddsSwapHistory() throws {
        let metaId = UUID().uuidString

        try perform(on: .version23) { context in
            let metaAccount = NSEntityDescription.insertNewObject(forEntityName: "CDMetaAccount", into: context)
            metaAccount.setValue(metaId, forKey: "metaId")
            metaAccount.setValue("Test name", forKey: "name")
            metaAccount.setValue(false, forKey: "isSelected")
            try context.save()
        }

        let migrator = createMigrator()

        XCTAssertTrue(migrator.requiresMigration())

        migrator.performMigration()

        let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(
            ofType: NSSQLiteStoreType,
            at: storeURL,
            options: nil
        )
        let entityNames = Set(try XCTUnwrap(metadata[NSStoreModelVersionHashesKey] as? [String: Any]).keys)
        XCTAssertTrue(entityNames.contains("CDSwapHistoryRecord"))
        XCTAssertFalse(entityNames.contains("CDExchangerOrder"))

        let record = makeRecord(metaId: metaId)

        try perform(on: UserStorageParams.modelVersion) { context in
            let accounts = try context.fetch(NSFetchRequest<NSManagedObject>(entityName: "CDMetaAccount"))
            XCTAssertEqual(accounts.compactMap { $0.value(forKey: "metaId") as? String }, [metaId])

            try Self.insert(record, into: context)
            try context.save()
        }

        XCTAssertEqual(try fetchRecords(), [record])
    }

    func testVersion23MapperDecodesLegacyHashesAndRoundTripsStructuredHashes() throws {
        var record = makeRecord(metaId: "wallet")

        try perform(on: .version24) { [record] context in
            let entity = try Self.insert(record, into: context)
            entity.txHashes = try JSONEncoder().encode(["0xfa"])
            try context.save()
        }

        let expected = [SwapHistoryTxHash(chainId: "polkadot", hash: "0xfa", kind: .failed)]

        createMigrator().performMigration()

        try perform(on: UserStorageParams.modelVersion) { context in
            let entity = try XCTUnwrap(context.fetch(CDSwapHistoryRecord.fetchRequest()).first)
            let mapper = SwapHistoryRecordMapper()
            let decoded = try mapper.transform(entity: entity)
            XCTAssertEqual(decoded.txHashes, expected)

            try mapper.populate(entity: entity, from: decoded, using: context)
            let data = try XCTUnwrap(entity.txHashes)
            XCTAssertEqual(try JSONDecoder().decode([SwapHistoryTxHash].self, from: data), expected)
            try context.save()
        }

        record.txHashes = expected
        XCTAssertEqual(try fetchRecords(), [record])
    }
}

private extension SwapHistoryMigrationTests {
    func makeRecord(metaId: MetaAccountModel.Id) -> SwapHistoryRecord {
        let pay = ChainAssetId(chainId: "polkadot", assetId: 0)
        let receive = ChainAssetId(chainId: "hydration", assetId: 1)

        return SwapHistoryRecord(
            localId: UUID(),
            metaId: metaId,
            createdAt: Date(timeIntervalSince1970: 1_800_000_000),
            payChainAssetId: pay,
            receiveChainAssetId: receive,
            feeChainAssetId: pay,
            amountIn: 10_000_000_000,
            amountOutEstimate: 1_000_000,
            routeKind: .onChain,
            status: .failed,
            legs: [SwapHistoryLeg(assetOut: receive, label: .transfer)]
        )
    }

    @discardableResult
    static func insert(
        _ record: SwapHistoryRecord,
        into context: NSManagedObjectContext
    ) throws -> CDSwapHistoryRecord {
        let entity = NSEntityDescription.insertNewObject(forEntityName: "CDSwapHistoryRecord", into: context)
        let row = try XCTUnwrap(entity as? CDSwapHistoryRecord)
        try SwapHistoryRecordMapper().populate(entity: row, from: record, using: context)
        return row
    }

    func fetchRecords() throws -> [SwapHistoryRecord] {
        try perform(on: UserStorageParams.modelVersion) { context in
            let mapper = SwapHistoryRecordMapper()
            return try context.fetch(CDSwapHistoryRecord.fetchRequest()).map { try mapper.transform(entity: $0) }
        }
    }

    func createMigrator() -> UserStorageMigrator {
        UserStorageMigrator(
            targetVersion: UserStorageParams.modelVersion,
            storeURL: storeURL,
            modelDirectory: modelDirectory,
            keystore: InMemoryKeychain(),
            settings: InMemorySettingsManager(),
            fileManager: FileManager.default
        )
    }

    func perform<T>(
        on version: UserStorageVersion,
        _ body: @escaping (NSManagedObjectContext) throws -> T
    ) throws -> T {
        let modelURL = try XCTUnwrap(
            Bundle.main.url(forResource: version.rawValue, withExtension: "mom", subdirectory: modelDirectory)
        )
        let settings = CoreDataPersistentSettings(
            databaseDirectory: databaseDirectory,
            databaseName: databaseName,
            incompatibleModelStrategy: .ignore
        )
        let service = CoreDataService(
            configuration: CoreDataServiceConfiguration(modelURL: modelURL, storageType: .persistent(settings: settings))
        )
        let completed = expectation(description: "Access swap history store")
        var result: Result<T, Error>?

        service.performAsync { context, error in
            result = Result {
                if let error {
                    throw error
                }

                return try body(XCTUnwrap(context))
            }
            completed.fulfill()
        }

        wait(for: [completed], timeout: 10)
        try service.close()
        return try XCTUnwrap(result).get()
    }
}
