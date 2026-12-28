import CoreData
@testable import novawallet
import Operation_iOS
import XCTest

final class SubstrateStorageMigrationTests: XCTestCase {
    private let storeURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).sqlite")

    override func tearDown() {
        ["", "-wal", "-shm"].forEach { try? FileManager.default.removeItem(atPath: storeURL.path + $0) }
        super.tearDown()
    }

    func testNativeTransactionSurvivesMigrationFromVersion40WithoutNonce() throws {
        let migrator = SubstrateStorageMigrator(
            storeURL: storeURL,
            modelDirectory: SubstrateStorageParams.modelDirectory,
            model: .current,
            fileManager: .default
        )
        let oldContext = try makeContext(for: .version40, migrator: migrator)
        let row = NSEntityDescription.insertNewObject(forEntityName: "CDTransactionItem", into: oldContext)
        let hash = "0x" + String(repeating: "01", count: 32)
        let sender = "0x" + String(repeating: "02", count: 20)
        row.setValuesForKeys([
            "identifier": "\(hash) - 2", "txHash": hash, "source": 2, "chainId": "eip155:1", "status": 0,
            "sender": sender, "moduleName": "EvmNative", "callName": "Transaction"
        ])
        try oldContext.save()
        let oldCoordinator = try XCTUnwrap(oldContext.persistentStoreCoordinator)
        try oldCoordinator.persistentStores.forEach { try oldCoordinator.remove($0) }

        XCTAssertTrue(migrator.requiresMigration())
        migrator.performMigration()

        XCTAssertFalse(migrator.requiresMigration())
        let context = try makeContext(for: .current, migrator: migrator)
        let rows = try context.fetch(NSFetchRequest<CDTransactionItem>(entityName: "CDTransactionItem"))
        XCTAssertEqual(rows.count, 1)
        let mapper = CodableCoreDataMapper<TransactionHistoryItem, CDTransactionItem>()
        let recovered = try mapper.transform(entity: XCTUnwrap(rows.first))
        XCTAssertEqual(recovered.identifier, "\(hash) - 2")
        XCTAssertEqual(recovered.txHash, hash)
        XCTAssertEqual(recovered.chainId, "eip155:1")
        XCTAssertEqual(recovered.source, .evmNative)
        XCTAssertEqual(recovered.sender, sender)
        XCTAssertEqual(recovered.callPath, .evmNativeTransaction)
        XCTAssertEqual(recovered.status, .pending)
        XCTAssertNil(recovered.nonce)
    }

    private func makeContext(
        for version: SubstrateStorageVersion,
        migrator: SubstrateStorageMigrator
    ) throws -> NSManagedObjectContext {
        let model = migrator.createManagedObjectModel(forResource: version.rawValue, modelDirectory: migrator.modelDirectory)
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: storeURL)
        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        return context
    }
}
