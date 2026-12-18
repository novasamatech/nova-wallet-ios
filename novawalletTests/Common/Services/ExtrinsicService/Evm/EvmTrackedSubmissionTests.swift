import BigInt
import Cuckoo
@testable import novawallet
import Operation_iOS
import SubstrateSdk
import XCTest

final class EvmTrackedSubmissionTests: XCTestCase {
    private let queue = OperationQueue()
    private let processingQueue = DispatchQueue(label: "tracking.tests")
    private let sender = Data(repeating: 1, count: 20)
    private let transactionHash = Data(repeating: 2, count: 32).toHex(includePrefix: true)
    private let blockHash = Data(repeating: 3, count: 32).toHex(includePrefix: true)
    private let engine = EvmTransactionTestEngine()
    private let logger = SubmissionLogger()

    func testForeignAndMalformedAcknowledgmentsKeepHashOfExactSignedBytes() throws {
        let cases: [(String, EvmTransactionPricing, String)] = [
            ("foreign legacy hash", .legacy(1), transactionHash),
            ("malformed type 2 hash", .eip1559(.init(maxFeePerGas: 3, maxPriorityFeePerGas: 1)), "malformed")
        ]

        for (label, pricing, response) in cases {
            engine.response = .success(Data("\"\(response)\"".utf8))
            try assertUncertainSubmission(label, pricing: pricing)
        }
    }

    func testPolicyRefusalAndLostReplyKeepLocalIdentityWithoutLoggingPayloads() throws {
        engine.response = .failure(JSONRPCError(message: "underpriced marker", code: -32000, data: "sentinel"))
        try assertUncertainSubmission("policy refusal")
        XCTAssertTrue(logger.warnings.contains { $0.contains("-32000") })

        engine.response = .failure(NSError(domain: "marker", code: 10))
        try assertUncertainSubmission("lost reply")
        XCTAssertFalse(logger.warnings.contains { $0.contains("marker") || $0.contains("sentinel") })
    }

    func testAmbiguousBaseFeeRefusalStillSavesPendingDraftAndStartsFreshTracking() throws {
        let chain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 1, isEthereumBased: true)
        let repository = SubstrateRepositoryFactory(storageFacade: SubstrateStorageTestFacade()).createTxRepository()
        let facade = MockTransactionTrackingFacadeProtocol()
        stub(facade) { $0.track(any()).thenDoNothing() }
        let factory = EvmTrackedSubmissionFactory(
            chain: chain,
            submissionService: makeService(),
            trackingFacade: facade,
            historyRepository: repository,
            operationQueue: queue
        )

        let rejection = JSONRPCError(message: "base fee higher than max fee per gas", code: -32000, data: nil)
        engine.response = .failure(rejection)
        let recipient = Data(repeating: 2, count: 20).toHex(includePrefix: true)
        let wrapper = factory.submitAndTrackWrapper(
            { $0.toAddress(recipient).sendingValue(1) },
            price: .init(gasLimit: 21000, pricing: .eip1559(.init(maxFeePerGas: 3, maxPriorityFeePerGas: 1))),
            signer: try DummySigner(cryptoType: .ethereumEcdsa),
            submissionGuard: nil
        ) { transaction in
            try PersistExtrinsicFactory.createTransferItem(
                source: .evmNative,
                chainAssetId: ChainAssetId(chainId: chain.chainId, assetId: 0),
                details: PersistTransferDetails(
                    sender: transaction.sender.toHex(includePrefix: true),
                    receiver: recipient,
                    amount: 1,
                    txHash: Data(hexString: transaction.transactionHash),
                    callPath: .evmNativeTransfer,
                    fee: nil,
                    feeAssetId: nil,
                    nonce: transaction.nonce
                )
            )
        }

        let sent = try run(wrapper)
        let localHash = try XCTUnwrap(engine.payload).keccak256().toHex(includePrefix: true)
        XCTAssertEqual(engine.methods, ["eth_sendRawTransaction"])
        XCTAssertEqual(sent.transactionHash, localHash)

        let requests = ArgumentCaptor<TransactionTrackingRequest>()
        verify(facade, times(1)).track(requests.capture())
        let request = try XCTUnwrap(requests.value)
        XCTAssertEqual(request.key, TransactionTrackingKey(chainId: chain.chainId, transactionHash: localHash))
        guard case .fresh = request.mode else { return XCTFail("Expected a fresh watch") }
        guard case let .evm(evidence) = request.evidence else { return XCTFail("Missing EVM evidence") }
        XCTAssertEqual(evidence.sender, sender)
        XCTAssertEqual(evidence.nonce, 7)

        let fetch = repository.fetchAllOperation(with: RepositoryFetchOptions())
        let drafts = try run(CompoundOperationWrapper(targetOperation: fetch))
        XCTAssertEqual(drafts.map(\.txHash), [localHash])
        XCTAssertEqual(drafts.first?.status, .pending)
        XCTAssertEqual(drafts.first?.nonce, "7")
    }

    func testOnlyPreBroadcastErrorsCarryRollbackEvidence() throws {
        XCTAssertThrowsError(try submit(builder: { _ in throw CommonError.undefined })) { error in
            guard case EvmTrackedSubmissionError.beforeBroadcast = error else {
                return XCTFail("Missing rollback evidence")
            }
        }

        XCTAssertThrowsError(try submit(cryptoType: .ed25519)) { error in
            guard case EvmTrackedSubmissionError.beforeBroadcast = error else {
                return XCTFail("Signing error lost rollback evidence")
            }
        }

        XCTAssertTrue(engine.methods.isEmpty)
        engine.response = .failure(JSONRPCError(message: "invalid signature", code: -32000, data: nil))
        XCTAssertThrowsError(try submit()) { XCTAssertTrue($0 is JSONRPCError) }
        XCTAssertEqual(engine.methods, ["eth_sendRawTransaction"])
        XCTAssertTrue(logger.warnings.isEmpty)
    }

    func testFreshWatchResolvesOnceOnReplacementAfterPendingAndUnavailableChecks() throws {
        // given
        let chain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 1, isEthereumBased: true)
        let replacement = EvmTransactionTestEngine()
        replacement.response = .success(includedReceipt())
        let registry = MockChainRegistryProtocol()
        stub(registry) { stub in
            stub.getChain(for: chain.chainId).thenReturn(chain)
            stub.getOneShotConnection(for: chain.chainId).thenReturn(engine, nil, replacement)
            stub.getConnection(for: chain.chainId).thenReturn(nil)
        }
        let routing = MockEvmRpcProxyRoutingProtocol()
        stub(routing) { $0.route(for: chain.chainId).thenReturn(nil) }
        let tracker = EvmTransactionTracker(
            chainRegistry: registry,
            proxyRouting: routing,
            eventCenter: MockEventCenterProtocol().applyingDefaultStub(),
            operationQueue: queue,
            logger: logger
        )
        let request = TransactionTrackingRequest(
            key: TransactionTrackingKey(chainId: chain.chainId, transactionHash: transactionHash),
            evidence: .evm(.init(sender: sender, nonce: 7)),
            mode: .fresh
        )
        let finished = expectation(description: "Original watch included once")
        finished.assertForOverFulfill = true
        let watch = try tracker.startWatch(for: request, chain: chain) { [blockHash] result in
            defer { finished.fulfill() }
            guard case let .decided(.included(inclusion)) = result else { return XCTFail("Missed inclusion") }
            XCTAssertEqual(inclusion.blockHash, blockHash)
        }

        // when
        // Keep the first check in flight while an extra refresh arrives.
        queue.isSuspended = true
        defer { queue.isSuspended = false }
        watch.checkNow()
        watch.checkNow()
        tracker.processingQueue.sync {}
        let pending = try observeCheckCompletion(on: tracker.processingQueue)
        queue.isSuspended = false
        wait(for: [pending], timeout: Constants.defaultExpectationDuration)
        watch.checkNow()
        watch.checkNow()
        wait(for: [finished], timeout: Constants.defaultExpectationDuration)

        // then
        watch.checkNow()
        tracker.processingQueue.sync {}
        verify(registry, times(3)).getOneShotConnection(for: chain.chainId)
        verify(registry, times(1)).getConnection(for: chain.chainId)
        XCTAssertEqual(engine.methods, ["eth_getTransactionCount", "eth_getTransactionReceipt"])
        XCTAssertEqual(replacement.methods, engine.methods)
        XCTAssertEqual(engine.cancelCount, 0)
    }

    func testOldReceiptOnlyWatchEndsUndecidedOnExplicitNull() {
        let finished = expectation(description: "Old watch ended")
        engine.response = .success(Data("null".utf8))
        let watcher = startWatcher { outcome in
            guard case .undecided = outcome else { return XCTFail("Missing nonce caused a drop") }
            finished.fulfill()
        }

        wait(for: [finished], timeout: Constants.defaultExpectationDuration)
        XCTAssertEqual(engine.methods, ["eth_getTransactionReceipt"])
        watcher.stop()
    }

    func testStopDetachesOutstandingCheckAndAnotherWatchCanFinish() throws {
        let dispatched = expectation(description: "Receipt dispatched")
        let finished = expectation(description: "Second watch ended")
        engine.onHold = { dispatched.fulfill() }
        let first = startWatcher { _ in XCTFail("Detached check completed twice") }
        wait(for: [dispatched], timeout: Constants.defaultExpectationDuration)

        first.stop()
        first.stop()
        processingQueue.sync {}
        XCTAssertEqual(engine.cancelCount, 0)

        let drained = try observeCheckCompletion(on: processingQueue)
        engine.onHold = nil
        engine.response = .success(includedReceipt())
        let second = startWatcher { [blockHash] outcome in
            defer { finished.fulfill() }
            guard case let .decided(.included(inclusion)) = outcome else { return XCTFail("Missed inclusion") }
            XCTAssertEqual(inclusion.blockHash, blockHash)
        }
        wait(for: [finished], timeout: Constants.defaultExpectationDuration)

        let release = try XCTUnwrap(engine.release)
        engine.release = nil
        release()
        wait(for: [drained], timeout: Constants.defaultExpectationDuration)
        withExtendedLifetime(first) {}
        XCTAssertEqual(engine.methods, ["eth_getTransactionReceipt", "eth_getTransactionReceipt"])
        second.stop()
    }
}

private extension EvmTrackedSubmissionTests {
    func includedReceipt() -> Data {
        Data("""
        {"transactionHash":"\(transactionHash)","blockHash":"\(blockHash)",
        "gasUsed":"0x1","effectiveGasPrice":"0x1","status":"0x1"}
        """.utf8)
    }

    func observeCheckCompletion(on processingQueue: DispatchQueue) throws -> XCTestExpectation {
        let check = try XCTUnwrap(queue.operations.first { $0 is BaseOperation<EvmTransactionMonitorState.Check> })
        let complete = try XCTUnwrap(check.completionBlock)
        let drained = expectation(description: "Check callback drained")
        check.completionBlock = {
            complete()
            processingQueue.async { drained.fulfill() }
        }

        return drained
    }

    func makeService() -> EvmTransactionService {
        let factory = EvmWebSocketOperationFactory(connection: engine)

        return EvmTransactionService(
            accountId: sender,
            operationFactory: factory,
            maxPriorityGasPriceProvider: nil,
            defaultGasPriceProvider: EvmLegacyGasPriceProvider(operationFactory: factory),
            gasLimitProvider: EvmConstantGasLimitProvider(value: 21000),
            nonceProvider: EvmConstantNonceProvider(value: 7),
            chainFormat: .ethereum,
            evmChainId: "0x1",
            operationQueue: queue,
            logger: logger
        )
    }

    func assertUncertainSubmission(_ label: String, pricing: EvmTransactionPricing = .legacy(1)) throws {
        engine.payload = nil
        let sendCount = engine.methods.count
        let warningCount = logger.warnings.count

        let sent = try submit(pricing: pricing)

        let bytes = try XCTUnwrap(engine.payload, label)
        XCTAssertEqual(sent.transactionHash, try bytes.keccak256().toHex(includePrefix: true), label)
        XCTAssertEqual(sent.nonce, 7, label)
        XCTAssertEqual(Array(engine.methods.dropFirst(sendCount)), ["eth_sendRawTransaction"], label)
        XCTAssertEqual(logger.warnings.count, warningCount + 1, label)
    }

    func submit(
        pricing: EvmTransactionPricing = .legacy(1),
        cryptoType: MultiassetCryptoType = .ethereumEcdsa,
        builder: @escaping EvmTransactionBuilderClosure = {
            $0.toAddress(Data(repeating: 2, count: 20).toHex(includePrefix: true)).sendingValue(1)
        }
    ) throws -> EvmSubmittedTransaction {
        let wrapper = makeService().createSubmissionWrapper(
            builder,
            price: EvmTransactionPrice(gasLimit: 21000, pricing: pricing),
            signer: try DummySigner(cryptoType: cryptoType),
            submissionGuard: nil
        )

        return try run(wrapper)
    }

    func run<T>(_ wrapper: CompoundOperationWrapper<T>) throws -> T {
        let completed = expectation(description: "Operation finished")
        wrapper.targetOperation.completionBlock = { completed.fulfill() }
        queue.addOperations(wrapper.allOperations, waitUntilFinished: false)
        wait(for: [completed], timeout: Constants.defaultExpectationDuration)
        return try wrapper.targetOperation.extractNoCancellableResultData()
    }

    func startWatcher(completion: @escaping EvmTransactionWatcher.Completion) -> EvmTransactionWatcher {
        let chain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 1, isEthereumBased: true)
        let watcher = EvmTransactionWatcher(
            makeQuery: { [engine] in EvmTransactionWatcher.Query(connection: engine, mode: .autoBalanced) },
            timing: EvmTransactionMonitorTiming(chain: chain),
            processingQueue: processingQueue,
            operationQueue: queue,
            logger: logger
        )

        processingQueue.sync {
            watcher.start(
                watching: EvmSubmittedTransaction(
                    transactionHash: transactionHash,
                    sender: sender,
                    nonce: nil
                ),
                submittedAt: Date().addingTimeInterval(-86500),
                deadline: 86400,
                completion: completion
            )
            watcher.checkNow()
        }

        return watcher
    }
}

final class EvmTransactionTestEngine: TestJSONRPCEngine {
    var response: Result<Data, Error> = .success(Data("null".utf8))
    var methods: [String] = []
    var payload: Data?
    var onHold: (() -> Void)?
    var release: (() -> Void)?
    var cancelCount = 0

    override func callMethod<P: Encodable, T: Decodable>(
        _ method: String,
        params: P?,
        options _: JSONRPCOptions,
        completion: ((Result<T, Error>) -> Void)?
    ) throws -> UInt16 {
        methods.append(method)
        let requestId = UInt16(methods.count)
        if let argument = (params as? [String])?.first {
            payload = try Data(hexString: argument)
        }

        let response: Result<Data, Error> = method == "eth_getTransactionCount"
            ? .success(Data("\"0x8\"".utf8)) : self.response
        let deliver = { [response] in
            DispatchQueue.global().async {
                completion?(Result { try JSONDecoder().decode(T.self, from: response.get()) })
            }
        }
        if let onHold {
            release = deliver
            onHold()
        } else {
            deliver()
        }

        return requestId
    }

    override func cancelForIdentifiers(_: [UInt16]) {
        cancelCount += 1
    }
}

private final class SubmissionLogger: LoggerProtocol {
    var warnings: [String] = []

    func warning(message: String, file _: String, function _: String, line _: Int) {
        warnings.append(message)
    }

    func verbose(message _: String, file _: String, function _: String, line _: Int) {}
    func debug(message _: String, file _: String, function _: String, line _: Int) {}
    func info(message _: String, file _: String, function _: String, line _: Int) {}
    func error(message _: String, file _: String, function _: String, line _: Int) {}
}
