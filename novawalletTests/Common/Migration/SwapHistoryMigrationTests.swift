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

        let migrator = UserStorageMigrator(
            targetVersion: UserStorageParams.modelVersion,
            storeURL: storeURL,
            modelDirectory: modelDirectory,
            keystore: InMemoryKeychain(),
            settings: InMemorySettingsManager(),
            fileManager: FileManager.default
        )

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
}

private extension SwapHistoryMigrationTests {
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
