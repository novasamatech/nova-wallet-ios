import BigInt
import Cuckoo
@testable import novawallet
import Operation_iOS
import SubstrateSdk
import XCTest

final class EvmHistoryResolutionTests: XCTestCase {
    private let storage = SubstrateStorageTestFacade()
    private lazy var repository = SubstrateRepositoryFactory(storageFacade: storage).createTxRepository()
    private let queue = OperationQueue()
    private let contract = Data(repeating: 1, count: 20).toHex(includePrefix: true)
    private let sender = Data(repeating: 2, count: 20).toHex(includePrefix: true)
    private let receiver = Data(repeating: 3, count: 20).toHex(includePrefix: true)
    private let transactionHash = Data(repeating: 4, count: 32).toHex(includePrefix: true)
    private let block = Data(repeating: 5, count: 32).toHex(includePrefix: true)

    func testNativeExecutionDoesNotProveDeliveryAndCannotBeDropped() throws {
        let native = row(.evmNative)
        let token = row(.evmAsset)
        try save([native, token])
        try resolve(.included(inclusion()))
        try resolve(.dropped(.nonceConsumed))

        XCTAssertEqual(try read(native).status, .success)
        XCTAssertEqual(try read(native).fee, "42")
        XCTAssertEqual(try read(token).status, .pending)
        XCTAssertEqual(try read(token).blockNumber, 8)
    }

    func testCreditReplacesDraftAmountAndSurvivesAnotherDraft() throws {
        let token = row(.evmAsset)
        try save([token])
        try resolve(.included(inclusion(logs: [transferLog()])))
        try save([token])

        let stored = try read(token)
        XCTAssertEqual(stored.status, .success)
        XCTAssertEqual(stored.amountInPlank, "90")
        XCTAssertEqual(stored.fee, "42")
        XCTAssertEqual(stored.blockNumber, 8)
    }

    func testObservedTransferBeforeDraftOnlyMergesMissingNonce() throws {
        let token = row(.evmAsset)
        try save([row(.evmAsset, status: .success)])
        try save([token])

        let stored = try read(token)
        XCTAssertEqual(stored.amountInPlank, "90")
        XCTAssertEqual(stored.nonce, "7")
        XCTAssertEqual(stored.fee, "42")
        XCTAssertEqual(stored.status, .success)
    }

    func testTransferEvidenceMustBeUniqueAndMatchAllParticipants() throws {
        let token = row(.evmAsset)
        try save([token])
        let log = try transferLog()

        for logs in [
            [],
            [try transferLog(contract: sender)],
            [try transferLog(sender: receiver)],
            [try transferLog(receiver: sender)],
            [try transferLog(topic: block)],
            [log, log]
        ] {
            try resolve(.included(inclusion(logs: logs)))
            XCTAssertEqual(try read(token).status, .pending)
        }
    }

    func testMalformedLogsDoNotSuppressExecutionEvidence() throws {
        let data = Data("""
        {"blockHash":"\(block)","transactionHash":"\(transactionHash)","status":"0x1",
        "gasUsed":"0x15","effectiveGasPrice":"0x2","logs":[{"topics":false}]}
        """.utf8)
        let receipt = try JSONDecoder().decode(EthereumTransactionReceipt.self, from: data)
        XCTAssertNil(receipt.logs)
        XCTAssertEqual(receipt.validated(for: transactionHash)?.fee, 42)
    }

    func testDropAndRevertInEitherOrderPreserveActualFee() throws {
        let token = row(.evmAsset)
        try save([token])
        try resolve(.dropped(.nonceConsumed))
        XCTAssertEqual(try read(token).fee, "0")

        try resolve(.includedFailed(inclusion(), .evmReverted))
        try resolve(.dropped(.nonceConsumed))

        XCTAssertEqual(try read(token).status, .failed)
        XCTAssertEqual(try read(token).fee, "42")
        XCTAssertEqual(try read(token).blockNumber, 8)
    }

    func testPickupFiltersBeforeDecodingAndRecoversLegacyRowsAfterRegistration() throws {
        let chain = makeChain()
        let hybrid = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 1, isEthereumBased: true)
        let registry = MockChainRegistryProtocol().applyDefault(for: [hybrid])
        let tracker = MockChainTransactionTracking()
        stub(tracker) { $0.canTrack(chain: any()).thenReturn(true) }
        let pickup = PendingTransactionPickup(
            storageFacade: storage,
            chainRegistry: registry,
            trackers: [tracker],
            logger: Logger.shared
        )
        let legacy = row(.substrate, chainId: chain.chainId, txHash: block)
        let ignored = row(.substrate, chainId: hybrid.chainId)
        try save([row(.evmAsset), row(.evmNative), legacy, ignored])

        let filter = NSPredicate.pendingEvmTransactions(pureEvmChainIds: [chain.chainId])
        let filtered: CoreDataRepository<TransactionHistoryItem, CDTransactionItem> =
            storage.createRepository(filter: filter, sortDescriptors: [])
        let fetch = filtered.fetchAllOperation(with: RepositoryFetchOptions())
        let fetched = try run(CompoundOperationWrapper(targetOperation: fetch))
        XCTAssertEqual(fetched.count, 3)
        XCTAssertTrue(try run(pickup.createRequestsWrapper()).isEmpty)

        _ = registry.applyDefault(for: [chain, hybrid])
        let recovered = try run(pickup.createRequestsWrapper())
        XCTAssertEqual(recovered.count, 2)
        XCTAssertEqual(Set(recovered.map(\.key.transactionHash)), [block, transactionHash])
    }
}

private extension EvmHistoryResolutionTests {
    func makeChain() -> ChainModel {
        let token = AssetModel(
            assetId: 1,
            icon: nil,
            name: nil,
            symbol: "TOKEN",
            precision: 18,
            priceId: nil,
            stakings: nil,
            type: AssetType.evmAsset.rawValue,
            typeExtras: .createFrom(evmContractAddress: contract),
            buyProviders: nil,
            sellProviders: nil,
            source: .user
        )

        return ChainModelGenerator.generateChain(
            assets: [token],
            defaultChainId: "chain",
            addressPrefix: 1,
            hasSubstrateRuntime: false,
            isEthereumBased: true
        )
    }

    func row(
        _ source: TransactionHistoryItemSource,
        status: TransactionHistoryItem.Status = .pending,
        chainId: String = "chain",
        txHash: String? = nil
    ) -> TransactionHistoryItem {
        let txHash = txHash ?? transactionHash
        return TransactionHistoryItem(
            identifier: TransactionHistoryItem.createIdentifier(from: txHash, source: source),
            source: source,
            chainId: chainId,
            assetId: source == .evmAsset ? 1 : 0,
            sender: sender,
            receiver: receiver,
            amountInPlank: status == .pending ? "100" : "90",
            status: status,
            txHash: txHash,
            timestamp: 100,
            fee: status == .pending ? "99" : "42",
            feeAssetId: nil,
            blockNumber: status == .pending ? nil : 8,
            txIndex: nil,
            callPath: source == .evmAsset ? .erc20Tranfer : .evmNativeTransaction,
            call: nil,
            swap: nil,
            nonce: status == .pending ? "7" : nil
        )
    }

    func transferLog(
        contract: String? = nil,
        sender: String? = nil,
        receiver: String? = nil,
        topic: String? = nil
    ) throws -> EthereumTransactionReceipt.Log {
        let signature = try XCTUnwrap(ERC20TransferEvent.topic)
        let padding = "0x" + String(repeating: "0", count: 24)
        return EthereumTransactionReceipt.Log(
            address: contract ?? self.contract,
            topics: [
                topic ?? signature.toHex(includePrefix: true),
                padding + (sender ?? self.sender).dropFirst(2),
                padding + (receiver ?? self.receiver).dropFirst(2)
            ],
            data: "0x" + String(repeating: "0", count: 62) + "5a",
            removed: false,
            transactionHash: transactionHash,
            blockHash: block
        )
    }

    func inclusion(logs: [EthereumTransactionReceipt.Log]? = nil) -> TransactionInclusion {
        let receipt = EthereumTransactionReceipt(
            blockHash: block,
            transactionHash: transactionHash,
            effectiveGasPrice: "0x2",
            gasUsed: "0x15",
            status: "0x1",
            blockNumber: "0x8",
            logs: logs
        )

        return TransactionInclusion(
            blockHash: block,
            blockNumber: 8,
            actualFee: receipt.fee,
            transfers: EvmEventParser().transfers(in: receipt)
        )
    }

    func resolve(_ outcome: TransactionTrackingOutcome) throws {
        let registry = MockChainRegistryProtocol().applyDefault(for: [makeChain()])
        let resolver = TransactionHistoryResolver(storageFacade: storage, chainRegistry: registry)
        let key = TransactionTrackingKey(chainId: "chain", transactionHash: transactionHash)
        try run(resolver.createResolutionWrapper(for: key, outcome: outcome))
    }

    func save(_ items: [TransactionHistoryItem]) throws {
        try run(CompoundOperationWrapper(targetOperation: repository.saveOperation({ items }, { [] })))
    }

    func read(_ item: TransactionHistoryItem) throws -> TransactionHistoryItem {
        let fetch = repository.fetchOperation(by: item.identifier, options: RepositoryFetchOptions())
        return try XCTUnwrap(run(CompoundOperationWrapper(targetOperation: fetch)))
    }

    func run<T>(_ wrapper: CompoundOperationWrapper<T>) throws -> T {
        let completed = expectation(description: "Operation finished")
        wrapper.targetOperation.completionBlock = { completed.fulfill() }
        queue.addOperations(wrapper.allOperations, waitUntilFinished: false)
        wait(for: [completed], timeout: Constants.defaultExpectationDuration)
        return try wrapper.targetOperation.extractNoCancellableResultData()
    }
}
