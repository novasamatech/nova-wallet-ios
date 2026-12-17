import BigInt
@testable import novawallet
import Operation_iOS
import SubstrateSdk
import XCTest

final class EvmTrackedSubmissionTests: XCTestCase {
    private let queue = OperationQueue()
    private let processingQueue = DispatchQueue(label: "tracking.tests")
    private let sender = Data(repeating: 1, count: 20)
    private let transactionHash = Data(repeating: 2, count: 32).toHex(includePrefix: true)
    private let engine = SubmissionEngine()
    private let logger = SubmissionLogger()

    func testForeignAndMalformedAcknowledgmentsKeepHashOfExactSignedBytes() throws {
        for pricing in [EvmTransactionPricing.legacy(1), .eip1559(.init(maxFeePerGas: 3, maxPriorityFeePerGas: 1))] {
            for response in [transactionHash, "malformed"] {
                engine.response = .success(Data("\"\(response)\"".utf8))
                let sent = try submit(pricing: pricing)
                let bytes = try XCTUnwrap(engine.payload)
                XCTAssertEqual(sent.transactionHash, try bytes.keccak256().toHex(includePrefix: true))
                XCTAssertEqual(sent.nonce, 7)
            }
        }

        XCTAssertEqual(engine.methods, Array(repeating: "eth_sendRawTransaction", count: 4))
        XCTAssertEqual(logger.warnings.count, 4)
    }

    func testPolicyRefusalAndLostReplyKeepLocalIdentityWithoutLoggingPayloads() throws {
        engine.response = .failure(JSONRPCError(message: "underpriced marker", code: -32000, data: "sentinel"))
        let sent = try submit()
        XCTAssertEqual(sent.transactionHash, try engine.payload?.keccak256().toHex(includePrefix: true))
        XCTAssertTrue(logger.warnings.contains { $0.contains("-32000") })

        engine.response = .failure(NSError(domain: "marker", code: 10))
        let lost = try submit()
        XCTAssertEqual(lost.transactionHash, try engine.payload?.keccak256().toHex(includePrefix: true))
        XCTAssertEqual(logger.warnings.count, 2)
        XCTAssertFalse(logger.warnings.contains { $0.contains("marker") || $0.contains("sentinel") })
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

    func testStopDetachesOutstandingCheckAndAnotherWatchCanFinish() {
        let dispatched = expectation(description: "Receipt dispatched")
        let finished = expectation(description: "Second watch ended")
        engine.onHold = { dispatched.fulfill() }
        let first = startWatcher { _ in XCTFail("Detached check completed twice") }
        wait(for: [dispatched], timeout: Constants.defaultExpectationDuration)

        first.stop()
        first.stop()
        processingQueue.sync {}
        XCTAssertEqual(engine.cancelCount, 0)
        engine.onHold = nil
        let second = startWatcher { _ in finished.fulfill() }
        wait(for: [finished], timeout: Constants.defaultExpectationDuration)

        engine.release?()
        engine.release = nil
        let drained = expectation(description: "Late response drained")
        queue.addBarrierBlock { self.processingQueue.async { drained.fulfill() } }
        wait(for: [drained], timeout: Constants.defaultExpectationDuration)
        XCTAssertEqual(engine.methods.count, 2)
        second.stop()
    }
}

private extension EvmTrackedSubmissionTests {
    func submit(
        pricing: EvmTransactionPricing = .legacy(1),
        cryptoType: MultiassetCryptoType = .ethereumEcdsa,
        builder: @escaping EvmTransactionBuilderClosure = {
            $0.toAddress(Data(repeating: 2, count: 20).toHex(includePrefix: true)).sendingValue(1)
        }
    ) throws -> EvmSubmittedTransaction {
        let service = EvmTransactionService(
            accountId: sender,
            operationFactory: EvmWebSocketOperationFactory(connection: engine),
            maxPriorityGasPriceProvider: nil,
            defaultGasPriceProvider: EvmConstantGasPriceProvider(value: 1),
            gasLimitProvider: EvmConstantGasLimitProvider(value: 21000),
            nonceProvider: EvmConstantNonceProvider(value: 7),
            chainFormat: .ethereum,
            evmChainId: "0x1",
            operationQueue: queue,
            logger: logger
        )
        let wrapper = service.createSubmissionWrapper(
            builder,
            price: EvmTransactionPrice(gasLimit: 21000, pricing: pricing),
            signer: try DummySigner(cryptoType: cryptoType)
        )

        let completed = expectation(description: "Submission finished")
        wrapper.targetOperation.completionBlock = { completed.fulfill() }
        queue.addOperations(wrapper.allOperations, waitUntilFinished: false)
        wait(for: [completed], timeout: Constants.defaultExpectationDuration)
        return try wrapper.targetOperation.extractNoCancellableResultData()
    }

    func startWatcher(completion: @escaping EvmTransactionWatcher.Completion) -> EvmTransactionWatcher {
        let chain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 1, isEthereumBased: true)
        let watcher = EvmTransactionWatcher(
            queryOperationFactory: EvmWebSocketOperationFactory(connection: engine),
            timing: EvmTransactionMonitorTiming(chain: chain),
            processingQueue: processingQueue,
            operationQueue: queue,
            logger: logger
        )

        processingQueue.sync {
            watcher.start(
                watching: EvmSubmittedTransaction(transactionHash: transactionHash, sender: sender, nonce: nil),
                submittedAt: Date().addingTimeInterval(-86500),
                deadline: 86400,
                completion: completion
            )
            watcher.checkNow()
        }

        return watcher
    }
}

private final class SubmissionEngine: TestJSONRPCEngine {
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
        if let argument = (params as? [String])?.first {
            payload = try Data(hexString: argument)
        }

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

        return UInt16(methods.count)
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
