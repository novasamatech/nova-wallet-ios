import BigInt
import CoreData
import Cuckoo
@testable import novawallet
import Operation_iOS
import SubstrateSdk
import Web3Core
import XCTest

final class EvmHistoryResolutionTests: XCTestCase {
    fileprivate typealias Log = EthereumTransactionReceipt.Log
    private var storage = SubstrateStorageTestFacade()
    private var repository: AnyDataProviderRepository<TransactionHistoryItem> {
        SubstrateRepositoryFactory(storageFacade: storage).createTxRepository()
    }

    private let queue = OperationQueue()
    private let contract = Data(repeating: 1, count: 20).toHex(includePrefix: true)
    private let sender = Data(repeating: 2, count: 20).toHex(includePrefix: true)
    private let receiver = Data(repeating: 3, count: 20).toHex(includePrefix: true)
    private let transactionBytes = Data(repeating: 4, count: 32)
    private let blockBytes = Data(repeating: 5, count: 32)
    private var transactionHash: String { transactionBytes.toHex(includePrefix: true) }
    private var block: String { blockBytes.toHex(includePrefix: true) }

    func testLegacyDraftWithoutNonceRejectsAnotherRecipientOrChain() throws {
        var draft = row(.evmAsset)
        draft.nonce = nil
        try save([draft])
        let other = try transferLog(receiver: contract)
        try process(other, response: .success(JSONEncoder().encode(receipt(logs: [other]))))
        let reverse = try transferLog(sender: receiver, receiver: sender)
        let response = try JSONEncoder().encode(receipt(logs: [reverse]))
        try process(reverse, response: .success(response), subscriber: receiver)
        try save([row(.evmAsset, chainId: "other")])
        let stored = try read(draft)
        XCTAssertEqual(stored.status, .pending)
        XCTAssertEqual(stored.receiver, receiver)
        XCTAssertEqual(stored.chainId, draft.chainId)
        XCTAssertNil(stored.nonce)
    }

    func testAmbiguousOutgoingEventsCannotPromoteWithoutValidatedReceipt() throws {
        let token = row(.evmAsset)
        let first = try transferLog(amountHex: "28")
        let second = try transferLog(receiver: contract, amountHex: "32")
        try process(first, response: .failure(JSONRPCOperationError.timeout))
        XCTAssertNil(try fetch(token))
        try save([token])
        try process(first, response: .success(Data("null".utf8)))
        XCTAssertEqual(try read(token).status, .pending)
        try process(first, response: .success(JSONEncoder().encode(receipt(logs: [first, second]))))
        XCTAssertEqual(try read(token).status, .pending)
        XCTAssertEqual(try read(token).amountInPlank, "100")
    }

    func testReceivingWalletCannotConfirmAmbiguousPaymentBeforeOrAfterDraft() throws {
        let token = row(.evmAsset)
        let first = try transferLog(amountHex: "28")
        let second = try transferLog(amountHex: "32")
        try process(first, response: .failure(JSONRPCOperationError.timeout), subscriber: receiver)
        XCTAssertEqual(try read(token).status, .pending)
        XCTAssertEqual(try read(token).amountInPlank, "40")
        try save([token])
        XCTAssertEqual(try read(token).amountInPlank, "100")
        try process(first, response: .success(Data("null".utf8)), subscriber: receiver)
        try resolve(.included(inclusion(logs: [first, second])))

        let stored = try read(token)
        XCTAssertEqual(stored.status, .pending)
        XCTAssertEqual(stored.amountInPlank, "100")
        XCTAssertEqual(stored.fee, "42")
        XCTAssertEqual(stored.nonce, "7")
    }

    func testIncomingCreditSurvivesOutgoingEventOutsideSubscription() throws {
        let outgoing = try transferLog(contract: receiver)
        let incoming = try transferLog(sender: contract, receiver: sender, amountHex: "01")
        let response = try JSONEncoder().encode(receipt(logs: [outgoing, incoming]))
        try process(incoming, response: .success(response))

        let stored = try read(row(.evmAsset))
        XCTAssertEqual(stored.status, .success)
        XCTAssertEqual(stored.amountInPlank, "1")
        XCTAssertEqual(stored.receiver, sender)
    }

    func testVerifiedPaymentWinsInEitherRebateOrder() throws {
        let token = row(.evmAsset)
        let payment = try transferLog()
        let rebate = try transferLog(sender: contract, receiver: sender, amountHex: "01")
        let success = Result<Data, Error>.success(try JSONEncoder().encode(receipt(logs: [payment, rebate])))
        let timeout = Result<Data, Error>.failure(JSONRPCOperationError.timeout)

        for (label, rebateFirst) in [("rebate timeout first", true), ("rebate timeout last", false)] {
            storage = SubstrateStorageTestFacade()
            try process(rebate, response: rebateFirst ? timeout : success)
            XCTAssertEqual(try fetch(token)?.status, rebateFirst ? .pending : nil, label)
            try process(payment, response: success)
            XCTAssertEqual(try read(token).receiver, receiver, label)
            XCTAssertEqual(try read(token).status, .success, label)
            try process(rebate, response: rebateFirst ? success : timeout)
            let stored = try read(token)
            XCTAssertEqual(stored.status, .success, label)
            XCTAssertEqual(stored.amountInPlank, "90", label)
            XCTAssertEqual(stored.receiver, receiver, label)
            XCTAssertEqual(stored.assetId, token.assetId, label)
            XCTAssertNil(stored.nonce, label)
        }

        try save([token])
        try checkLateDraft(status: .success, amount: "90", label: "matching payment")
        try resolve(.included(inclusion(logs: [payment, rebate])))
        XCTAssertEqual(try read(token).status, .success)
    }

    func testLateDraftCorrectsMismatchedPaymentIdentity() throws {
        for (label, payment, payee, assetId) in [
            ("wrong payee", try transferLog(receiver: contract), contract, UInt32(1)),
            ("wrong token", try transferLog(contract: receiver), receiver, UInt32(2))
        ] {
            storage = SubstrateStorageTestFacade()
            try process(payment, response: .success(JSONEncoder().encode(receipt(logs: [payment]))))
            let token = row(.evmAsset)
            let observed = try read(token)
            XCTAssertEqual(observed.status, .success, label)
            XCTAssertEqual(observed.assetId, assetId, label)
            XCTAssertEqual(observed.receiver, payee, label)
            try save([token])
            try checkLateDraft(status: .pending, amount: "100", label: label)
            try resolve(.included(inclusion(logs: [payment])))
            XCTAssertEqual(try read(token).status, .pending, label)
        }
    }

    func testIncomingEventIsKeptDuringOutageUntilAnOutgoingDraftIdentifiesThePayment() throws {
        let token = row(.evmAsset)
        let payment = try transferLog()
        let rebate = try transferLog(sender: contract, receiver: sender, amountHex: "01")
        try process(rebate, response: .failure(JSONRPCOperationError.timeout))
        XCTAssertEqual(try read(token).receiver, sender)
        XCTAssertEqual(try read(token).amountInPlank, "1")

        try save([token])
        XCTAssertEqual(try read(token).receiver, receiver)
        XCTAssertEqual(try read(token).nonce, "7")
        XCTAssertEqual(try read(token).status, .pending)
        try resolve(.included(inclusion(logs: [payment, rebate])))
        let stored = try read(token)
        XCTAssertEqual(stored.status, .success)
        XCTAssertEqual(stored.amountInPlank, "90")
        XCTAssertEqual(stored.receiver, receiver)
    }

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

    func testCorrectedDraftKeepsReceiptFeeWithoutBlockNumber() throws {
        let token = row(.evmAsset)
        let other = try transferLog(receiver: contract)
        try process(other, response: .failure(JSONRPCOperationError.timeout), subscriber: contract)
        try resolve(.included(inclusion(logs: [other], blockNumber: nil)))
        XCTAssertEqual(try read(token).status, .success)
        try save([token])
        let stored = try read(token)
        XCTAssertEqual(stored.receiver, receiver)
        XCTAssertEqual(stored.status, .pending)
        XCTAssertEqual(stored.fee, "42")
        try save([token])
        XCTAssertEqual(try read(token).fee, "42")
    }

    func testTransferEvidenceMustBeUniqueAndMatchAllParticipants() throws {
        let token = row(.evmAsset)
        try save([token])
        let log = try transferLog()

        for (label, logs) in [
            ("wrong token", [try transferLog(contract: sender)]),
            ("wrong sender", [try transferLog(sender: receiver)]),
            ("wrong payee", [try transferLog(receiver: sender)]),
            ("wrong event", [try transferLog(topic: block)]),
            ("duplicate", [log, log])
        ] {
            try resolve(.included(inclusion(logs: logs, blockNumber: nil)))
            XCTAssertEqual(try read(token).status, .pending, label)
        }

        try resolve(.included(inclusion(logs: [log], blockNumber: nil)))
        try save([token])
        let stored = try read(token)
        XCTAssertEqual(stored.status, .success)
        XCTAssertEqual(stored.amountInPlank, "90")
        XCTAssertEqual(stored.fee, "42")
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
        XCTAssertEqual(try read(token).status, .failed)
        XCTAssertEqual(try read(token).fee, "0")
        try resolve(.includedFailed(inclusion(blockNumber: nil), .evmReverted))
        try save([token])
        try resolve(.dropped(.nonceConsumed))
        XCTAssertEqual(try read(token).status, .failed)
        XCTAssertEqual(try read(token).fee, "42")
        XCTAssertNil(try read(token).blockNumber)
    }

    func testPickupFiltersBeforeDecodingAndRecoversLegacyRowsAfterRegistration() throws {
        let chain = makeChain()
        let hybrid = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 1, isEthereumBased: true)
        let registry = MockChainRegistryProtocol().applyDefault(for: [hybrid])
        let tracker = MockChainTransactionTracking()
        stub(tracker) { $0.canTrack(chain: any()).thenReturn(true) }
        let pickup = PendingTransactionPickup(
            storageFacade: storage, chainRegistry: registry, trackers: [tracker], logger: Logger.shared
        )
        var legacy = row(.substrate, chainId: chain.chainId, txHash: blockBytes)
        legacy.nonce = nil
        try save([row(.evmAsset), row(.evmNative), legacy])
        let seeded = expectation(description: "Malformed Substrate transaction")
        storage.databaseService.performAsync { context, error in
            defer { seeded.fulfill() }
            guard let context else { return XCTFail("Missing context \(String(describing: error))") }
            let item = NSEntityDescription.insertNewObject(forEntityName: "CDTransactionItem", into: context)
            item.setValuesForKeys(["identifier": "broken", "chainId": hybrid.chainId, "source": 0, "status": 0])
            do { try context.save() } catch { XCTFail("Could not save malformed row \(error)") }
        }
        wait(for: [seeded], timeout: Constants.defaultExpectationDuration)
        let broken = repository.fetchOperation(by: "broken", options: .init())
        XCTAssertThrowsError(try run(CompoundOperationWrapper(targetOperation: broken))) {
            XCTAssertTrue($0 is DecodingError)
        }
        XCTAssertTrue(try run(pickup.createRequestsWrapper()).isEmpty)

        _ = registry.applyDefault(for: [chain, hybrid])
        let recovered = try run(pickup.createRequestsWrapper())
        XCTAssertEqual(recovered.count, 2)
        XCTAssertEqual(Set(recovered.map(\.key.transactionHash)), [block, transactionHash])
        for request in recovered {
            let hash = request.key.transactionHash
            XCTAssertTrue(request.mode.isRecovered, hash)
            XCTAssertEqual(request.key.chainId, chain.chainId, hash)
            switch request.evidence {
            case let .evm(evidence):
                XCTAssertEqual(evidence.sender, try sender.toEthereumAccountId(), hash)
                XCTAssertEqual(evidence.nonce, hash == block ? nil : 7, hash)
            }
        }
    }
}

private extension EvmHistoryResolutionTests {
    func checkLateDraft(status: TransactionHistoryItem.Status, amount: String, label: String) throws {
        let token = row(.evmAsset)
        let stored = try read(token)
        XCTAssertEqual(stored.status, status, label)
        XCTAssertEqual(stored.amountInPlank, amount, label)
        XCTAssertEqual(stored.receiver, receiver, label)
        XCTAssertEqual(stored.assetId, token.assetId, label)
        XCTAssertEqual(stored.blockNumber, 8, label)
        XCTAssertEqual(stored.fee, "42", label)
        XCTAssertEqual(stored.nonce, "7", label)
    }

    func process(_ log: Log, response: Result<Data, Error>, subscriber: AccountAddress? = nil) throws {
        let data = try JSONEncoder().encode(log)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["blockNumber"] = "0x8"
        object["logIndex"] = "0x0"
        object["transactionIndex"] = "0x0"
        let event = try JSONDecoder().decode(EventLog.self, from: JSONSerialization.data(withJSONObject: object))
        let registry = MockChainRegistryProtocol()
        let engine = EvmTransactionTestEngine()
        engine.response = response
        stub(registry) { $0.getOneShotConnection(for: any()).thenReturn(engine) }
        let eventCenter = MockEventCenterProtocol()
        stub(eventCenter) { $0.notify(with: any()).thenDoNothing() }

        let assetId = ChainAssetId(chainId: "chain", assetId: log.address == contract ? 1 : 2)
        let asset = EvmAssetContractId(chainAssetId: assetId, contract: log.address)
        let updater = ContractTransactionHistoryUpdater(
            repository: repository, chainRegistry: registry, operationQueue: queue, eventCenter: eventCenter,
            accountId: try (subscriber ?? sender).toEthereumAccountId(), assetContracts: [asset], logger: Logger.shared
        )

        let saved = expectation(description: "Subscription write completed")
        updater.processERC20Transfer(event: event)
        queue.addBarrierBlock { saved.fulfill() }
        wait(for: [saved], timeout: Constants.defaultExpectationDuration)
        XCTAssertEqual(engine.methods, ["eth_getTransactionReceipt"])
    }

    func makeChain() -> ChainModel {
        let token = AssetModel(
            assetId: 1, icon: nil, name: nil, symbol: "TOKEN", precision: 18, priceId: nil, stakings: nil,
            type: AssetType.evmAsset.rawValue, typeExtras: .createFrom(evmContractAddress: contract),
            buyProviders: nil, sellProviders: nil, source: .user
        )
        return ChainModelGenerator.generateChain(
            assets: [token], defaultChainId: "chain", addressPrefix: 1, hasSubstrateRuntime: false, isEthereumBased: true
        )
    }

    func row(_ source: TransactionHistoryItemSource, chainId: String = "chain", txHash: Data? = nil) -> TransactionHistoryItem {
        let details = PersistTransferDetails(
            sender: sender, receiver: receiver, amount: 100, txHash: txHash ?? transactionBytes,
            callPath: source == .evmAsset ? .erc20Tranfer : .evmNativeTransaction,
            fee: 99, feeAssetId: nil, nonce: 7
        )
        let asset = ChainAssetId(chainId: chainId, assetId: source == .evmAsset ? 1 : 0)
        return PersistExtrinsicFactory.createTransferItem(source: source, chainAssetId: asset, details: details)
    }

    func transferLog(
        contract: String? = nil,
        sender: String? = nil,
        receiver: String? = nil,
        topic: String? = nil,
        amountHex: String = "5a"
    ) throws -> Log {
        let signature = try XCTUnwrap(ERC20TransferEvent.topic)
        let padding = "0x" + String(repeating: "0", count: 24)
        return Log(
            address: contract ?? self.contract,
            topics: [
                topic ?? signature.toHex(includePrefix: true),
                padding + (sender ?? self.sender).dropFirst(2),
                padding + (receiver ?? self.receiver).dropFirst(2)
            ],
            data: "0x" + String(repeating: "0", count: 62) + amountHex,
            removed: false, transactionHash: transactionHash, blockHash: block
        )
    }

    func receipt(logs: [Log]?) -> EthereumTransactionReceipt {
        EthereumTransactionReceipt(
            blockHash: block, transactionHash: transactionHash, effectiveGasPrice: "0x2",
            gasUsed: "0x15", status: "0x1", blockNumber: "0x8", logs: logs
        )
    }

    func inclusion(logs: [Log]? = nil, blockNumber: UInt64? = 8) -> TransactionInclusion {
        let receipt = receipt(logs: logs)
        return TransactionInclusion(
            blockHash: block, blockNumber: blockNumber, actualFee: receipt.fee,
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
        try XCTUnwrap(fetch(item))
    }

    func fetch(_ item: TransactionHistoryItem) throws -> TransactionHistoryItem? {
        let operation = repository.fetchOperation(by: item.identifier, options: .init())
        return try run(CompoundOperationWrapper(targetOperation: operation))
    }

    func run<T>(_ wrapper: CompoundOperationWrapper<T>) throws -> T {
        let completed = expectation(description: "Operation finished")
        wrapper.targetOperation.completionBlock = { completed.fulfill() }
        queue.addOperations(wrapper.allOperations, waitUntilFinished: false)
        wait(for: [completed], timeout: Constants.defaultExpectationDuration)
        return try wrapper.targetOperation.extractNoCancellableResultData()
    }
}
