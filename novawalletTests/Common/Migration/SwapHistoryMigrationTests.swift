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

        perform(on: .version23) { context in
            let metaAccount = NSEntityDescription.insertNewObject(forEntityName: "CDMetaAccount", into: context)
            metaAccount.setValue(metaId, forKey: "metaId")
            metaAccount.setValue("Test name", forKey: "name")
            metaAccount.setValue(false, forKey: "isSelected")
            try? context.save()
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
        var metaIds: [String] = []
        var recordSaveError: Error?

        perform(on: UserStorageParams.modelVersion) { context in
            let accounts = (try? context.fetch(NSFetchRequest<NSManagedObject>(entityName: "CDMetaAccount"))) ?? []
            metaIds = accounts.compactMap { $0.value(forKey: "metaId") as? String }

            _ = NSEntityDescription.insertNewObject(forEntityName: "CDSwapHistoryRecord", into: context)

            do {
                try context.save()
            } catch {
                recordSaveError = error
            }
        }

        XCTAssertTrue(entityNames.contains("CDSwapHistoryRecord"))
        XCTAssertFalse(entityNames.contains("CDExchangerOrder"))
        XCTAssertNil(recordSaveError)
        XCTAssertEqual(metaIds, [metaId])
    }

    func testVersion23DecodesLegacyHashesAndRoundTripsStructuredHashes() throws {
        perform(on: .version24) { context in
            let record = NSEntityDescription.insertNewObject(forEntityName: "CDSwapHistoryRecord", into: context)
            record.setValue(UUID().uuidString, forKey: "localId")
            record.setValue("wallet", forKey: "metaId")
            record.setValue(Date(), forKey: "createdAt")
            record.setValue("polkadot", forKey: "payChainId")
            record.setValue("hydration", forKey: "receiveChainId")
            record.setValue("polkadot", forKey: "feeChainId")
            record.setValue("10000000000", forKey: "amountIn")
            record.setValue("1000000", forKey: "amountOutEstimate")
            record.setValue(SwapHistoryRouteKind.onChain.rawValue, forKey: "routeKind")
            record.setValue(SwapHistoryStatus.failed.rawValue, forKey: "status")
            record.setValue(try? JSONEncoder().encode([SwapHistoryLeg]()), forKey: "legs")
            record.setValue(try? JSONEncoder().encode(["0xfa"]), forKey: "txHashes")
            try? context.save()
        }

        let expected = [SwapHistoryTxHash(chainId: "polkadot", hash: "0xfa", kind: .failed)]

        perform(on: .version24) { context in
            do {
                let entity = try XCTUnwrap(context.fetch(CDSwapHistoryRecord.fetchRequest()).first)
                let mapper = SwapHistoryRecordMapper()
                let record = try mapper.transform(entity: entity)
                XCTAssertEqual(record.txHashes, expected)

                try mapper.populate(entity: entity, from: record, using: context)
                let data = try XCTUnwrap(entity.txHashes)
                XCTAssertEqual(try JSONDecoder().decode([SwapHistoryTxHash].self, from: data), expected)
                try context.save()
            } catch {
                XCTFail("Failed to rewrite legacy hashes: \(error)")
            }
        }

        var records: [SwapHistoryRecord] = []

        perform(on: UserStorageParams.modelVersion) { context in
            let entities = (try? context.fetch(CDSwapHistoryRecord.fetchRequest())) ?? []
            records = entities.compactMap { try? SwapHistoryRecordMapper().transform(entity: $0) }
        }

        XCTAssertEqual(records.map(\.txHashes), [expected])
    }
}

private extension SwapHistoryMigrationTests {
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

    func perform(on version: UserStorageVersion, _ body: @escaping (NSManagedObjectContext) -> Void) {
        let modelURL = Bundle.main.url(forResource: version.rawValue, withExtension: "mom", subdirectory: modelDirectory)!
        let settings = CoreDataPersistentSettings(
            databaseDirectory: databaseDirectory,
            databaseName: databaseName,
            incompatibleModelStrategy: .ignore
        )
        let service = CoreDataService(
            configuration: CoreDataServiceConfiguration(modelURL: modelURL, storageType: .persistent(settings: settings))
        )
        let semaphore = DispatchSemaphore(value: 0)

        service.performAsync { context, _ in
            defer { semaphore.signal() }
            context.map(body)
        }

        semaphore.wait()
        try? service.close()
    }
}
