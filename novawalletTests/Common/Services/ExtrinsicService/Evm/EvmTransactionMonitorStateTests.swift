import BigInt
import Cuckoo
import NovaAuth
@testable import novawallet
import SubstrateSdk
import XCTest

final class EvmTransactionMonitorStateTests: XCTestCase {
    private let nonce: BigUInt = 7
    private let startedAt = Date(timeIntervalSince1970: 1_700_000_000)
    private let txHash = "0x5f7c0b5bbc2a3e2d7e4f6a1b9c8d7e6f5a4b3c2d1e0f9a8b7c6d5e4f3a2b1c0d"
    private let blockHash = "0x1a2b3c4d5e6f7a8b9c0d1e2f3a4b5c6d7e8f9a0b1c2d3e4f5a6b7c8d9e0f1a2b"
    private let timing = EvmTransactionMonitorTiming(
        pollInterval: 4,
        waitBudget: 120,
        droppedWindow: 36,
        minHeadCheckSpacing: 2,
        slowPollInterval: 36,
        idlePollInterval: 120
    )

    func testReceiptValidationForPollingAndDropVerification() {
        let success = makeReceipt(status: "0x1")
        let revert = makeReceipt(status: "0x0", transaction: txHash.uppercased())
        let zeroBlock = "0x" + String(repeating: "0", count: 64)
        let nonHexBlock = "0x" + String(repeating: "z", count: 64)
        let cases: [(String, EthereumTransactionReceipt, EvmTransactionMonitorState.Decision)] = [
            ("success", success, .success(success)),
            ("mixed-case revert", revert, .failure(revert)),
            ("missing status", makeReceipt(status: nil), .wait),
            ("unknown status", makeReceipt(status: "0x2"), .wait),
            ("foreign transaction", makeReceipt(status: "0x1", transaction: blockHash), .wait),
            ("missing block hash", makeReceipt(status: "0x1", block: ""), .wait),
            ("non-hex block hash", makeReceipt(status: "0x1", block: nonHexBlock), .wait),
            ("zero block hash", makeReceipt(status: "0x1", block: zeroBlock), .wait)
        ]

        for (label, receipt, expected) in cases {
            var state = makeState()
            XCTAssertEqual(state.decide(on: .receipt(receipt), at: time(4)), expected, label)
            XCTAssertEqual(state.decideVerification(.success(receipt)), expected, label)
        }
    }

    func testReceiptWinsOverConsumedNonce() {
        var state = makeState()
        XCTAssertEqual(decideConsumed(&state, at: [4, 8, 12, 16]), [.wait, .wait, .wait, .wait])

        let decision = state.decide(on: .receipt(makeReceipt(status: "0x1")), at: time(40))

        XCTAssertEqual(decision, .success(makeReceipt(status: "0x1")))
    }

    func testConsumedNonceVerifiesOnlyAfterFourChecksAndWindow() {
        var fastChecksState = makeState()
        var slowChecksState = makeState(nonce: nonce, deadline: 86400)

        let fastChecks = decideConsumed(&fastChecksState, at: [4, 8, 12, 16, 40])
        let slowChecks = decideConsumed(&slowChecksState, at: [4, 40, 44, 48])

        XCTAssertEqual(fastChecks, [.wait, .wait, .wait, .wait, .verifyDropped])
        XCTAssertEqual(slowChecks, [.wait, .wait, .wait, .verifyDropped])
    }

    func testNonceNotConsumedResetsStreak() {
        var resetState = makeState()
        _ = decideConsumed(&resetState, at: [4, 8, 12, 16])
        XCTAssertEqual(resetState.decide(on: .noReceipt(latestNonce: nonce), at: time(20)), .wait)
        var fewChecksState = resetState
        var shortWindowState = resetState

        let fewChecks = decideConsumed(&fewChecksState, at: [24, 64])
        let shortWindow = decideConsumed(&shortWindowState, at: [24, 28, 32, 40])

        XCTAssertEqual(fewChecks, [.wait, .wait])
        XCTAssertEqual(shortWindow, [.wait, .wait, .wait, .wait])
    }

    func testUnavailableCheckKeepsStreak() {
        var state = makeState()
        _ = decideConsumed(&state, at: [4, 8])

        XCTAssertEqual(state.decide(on: .unavailable, at: time(40)), .wait)
        XCTAssertEqual(decideConsumed(&state, at: [44, 48]), [.wait, .verifyDropped])
    }

    func testFreshWatchCanVerifyDropAfterWaiterBudgetExpires() {
        var state = makeState()

        XCTAssertEqual(state.decide(on: .noReceipt(latestNonce: nonce), at: time(121)), .wait)
        XCTAssertEqual(decideConsumed(&state, at: [124, 128, 132, 160]), [.wait, .wait, .wait, .verifyDropped])
    }

    func testRecoveredWatchDiscardsNonceAtOneDay() {
        XCTAssertEqual(EvmTransactionTracker.watchedNonce(from: nonce, mode: .recovered(rowAge: 86399)), nonce)
        XCTAssertNil(EvmTransactionTracker.watchedNonce(from: nonce, mode: .recovered(rowAge: 86400)))
    }

    func testChangeToManualNodeBeforeVerificationRequiresAnotherNonceOnSameEngine() throws {
        let engine = EvmTransactionTestEngine()
        let node = try XCTUnwrap(ChainModelGenerator.generate(count: 1).first?.nodes.first)
        let check = ["eth_getTransactionCount", "eth_getTransactionReceipt"]
        let evidence = Array(repeating: check, count: 4).flatMap { $0 }

        assertDropAfterSwitch {
            let mode: ChainModel.ConnectionMode = engine.methods.count < evidence.count ? .autoBalanced : .manual(node)
            return EvmTransactionWatcher.Query(connection: engine, mode: mode)
        }

        XCTAssertEqual(engine.methods, evidence + check + ["eth_getTransactionReceipt"])
    }

    func testNovaPublicationBeforeVerificationRequiresFreshNonceOnRetainedEngine() throws {
        // given
        let chain = ChainModelGenerator.generateChain(
            defaultChainId: KnowChainId.ethereum,
            generatingAssets: 1,
            addressPrefix: 0,
            isEthereumBased: true
        ).updatingConnectionMode(for: .novaRpc)
        let engine = EvmTransactionTestEngine()
        let registry = MockChainRegistryProtocol()
        stub(registry) { stub in
            stub.getChain(for: chain.chainId).thenReturn(chain)
            stub.getOneShotConnection(for: chain.chainId).thenReturn(engine)
        }

        let route = try EvmRpcProxyRoute(
            context: NovaAuthContext(origin: NovaAuthOrigin("https://proxy.example"), generation: 1),
            socketClient: MockNovaAuthSocketClientProtocol(),
            path: "/v1/erpc/evm/1"
        )
        let check = ["eth_getTransactionCount", "eth_getTransactionReceipt"]
        let fallbackChecks = Array(repeating: check, count: 4).flatMap { $0 }
        let routing = MockEvmRpcProxyRoutingProtocol()
        stub(routing) { stub in
            stub.route(for: chain.chainId).then { _ in
                engine.methods.count < fallbackChecks.count ? nil : route
            }
        }
        let tracker = EvmTransactionTracker(
            chainRegistry: registry,
            proxyRouting: routing,
            eventCenter: MockEventCenterProtocol().applyingDefaultStub(),
            operationQueue: OperationQueue(),
            logger: Logger.shared
        )

        // when
        assertDropAfterSwitch { tracker.makeQuery(for: chain.chainId) }

        // then
        XCTAssertEqual(engine.methods, fallbackChecks + check + ["eth_getTransactionReceipt"])
    }

    func testEngineChangeDuringNullVerificationRequiresFreshEvidenceBeforeDrop() {
        let original = EvmTransactionTestEngine()
        let replacement = EvmTransactionTestEngine()
        let check = ["eth_getTransactionCount", "eth_getTransactionReceipt"]
        let verification = Array(repeating: check, count: 4).flatMap { $0 } + ["eth_getTransactionReceipt"]

        assertDropAfterSwitch {
            let engine = original.methods.count < verification.count ? original : replacement
            return EvmTransactionWatcher.Query(connection: engine, mode: .autoBalanced)
        }

        XCTAssertEqual(original.methods, verification)
        XCTAssertEqual(replacement.methods, check + ["eth_getTransactionReceipt"])
    }

    func testDropVerificationRequiresExplicitNull() {
        let state = makeState()

        XCTAssertEqual(state.decideVerification(.success(nil)), .dropped)
        XCTAssertEqual(state.decideVerification(.failure(CommonError.undefined)), .wait)
    }

    func testTimingFallsBackToTwelveSecondBlocks() {
        let chain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0, isEthereumBased: true)

        let timing = EvmTransactionMonitorTiming(chain: chain)

        XCTAssertEqual(timing.interval(forAge: 119), 4)
        XCTAssertEqual(timing.interval(forAge: 120), 36)
        XCTAssertEqual(timing.interval(forAge: 3599), 36)
        XCTAssertEqual(timing.interval(forAge: 3600), 120)
        XCTAssertEqual(timing.waitBudget, 120)
        XCTAssertEqual(timing.droppedWindow, 36)
        XCTAssertEqual(timing.minHeadCheckSpacing, 2)
    }

    func testReceiptOnlyRecoveryAtDeadlineDistinguishesNullFromUnavailableEvidence() {
        var state = makeState(nonce: nil, deadline: 86400)
        XCTAssertEqual(state.decide(on: .noReceipt(latestNonce: nil), at: time(86399)), .wait)

        var missing = state
        var included = state
        let receipt = makeReceipt(status: "0x1")
        XCTAssertEqual(missing.decide(on: .noReceipt(latestNonce: nil), at: time(86400)), .stillPending)
        XCTAssertEqual(included.decide(on: .receipt(receipt), at: time(86400)), .success(receipt))

        XCTAssertEqual(state.decide(on: .unavailable, at: time(86400)), .wait)
        XCTAssertEqual(state.decide(on: .receipt(makeReceipt(status: nil)), at: time(86401)), .wait)
        XCTAssertEqual(state.decide(on: .noReceipt(latestNonce: nil), at: time(86402)), .stillPending)
    }

    func testDefinitiveSendRejectionRequiresUnambiguousEvidence() throws {
        let cases = [
            ("transaction underpriced", false),
            ("exceeds block gas limit", false),
            ("max fee per gas less than block base fee", false),
            ("base fee higher than max fee per gas", false),
            ("exceeds the configured cap", false),
            ("oversized data", false),
            ("already known", false),
            ("replacement transaction underpriced", false),
            ("insufficient funds for gas * price + value: balance 0, tx cost 21000", false),
            ("request timed out upstream", false),
            ("already known: invalid signature", false),
            ("invalid signature", true),
            ("max priority fee per gas higher than max fee per gas", true)
        ]

        for (message, isDefinitive) in cases {
            XCTAssertEqual(try decodeError(message: message).isDefinitiveEvmSendRejection, isDefinitive, message)
        }
    }
}

private extension EvmTransactionMonitorStateTests {
    func assertDropAfterSwitch(makeQuery: @escaping () -> EvmTransactionWatcher.Query?) {
        let queue = DispatchQueue(label: "tracking.drop.tests")
        let watcher = EvmTransactionWatcher(
            makeQuery: makeQuery,
            timing: EvmTransactionMonitorTiming(
                pollInterval: 0,
                waitBudget: 120,
                droppedWindow: 0,
                minHeadCheckSpacing: 0,
                slowPollInterval: 0,
                idlePollInterval: 0
            ),
            processingQueue: queue,
            operationQueue: OperationQueue(),
            logger: Logger.shared
        )
        let transaction = EvmSubmittedTransaction(
            transactionHash: txHash,
            sender: Data(repeating: 1, count: 20),
            nonce: nonce
        )
        let dropped = expectation(description: "Drop confirmed by current provider")
        queue.sync {
            watcher.start(watching: transaction, deadline: nil) { outcome in
                defer { dropped.fulfill() }
                guard case .decided(.dropped(.nonceConsumed)) = outcome else { return XCTFail("Unexpected result") }
            }
        }
        wait(for: [dropped], timeout: Constants.defaultExpectationDuration)
        watcher.stop()
    }

    func makeState() -> EvmTransactionMonitorState {
        makeState(nonce: nonce, deadline: nil)
    }

    func makeState(nonce: BigUInt?, deadline: TimeInterval?) -> EvmTransactionMonitorState {
        EvmTransactionMonitorState(
            transactionHash: txHash,
            nonce: nonce,
            timing: timing,
            startedAt: startedAt,
            deadline: deadline
        )
    }

    func makeReceipt(status: String?, transaction: String? = nil, block: String? = nil) -> EthereumTransactionReceipt {
        EthereumTransactionReceipt(
            blockHash: block ?? blockHash,
            transactionHash: transaction ?? txHash,
            effectiveGasPrice: "0x3b9aca00",
            gasUsed: "0x5208",
            status: status,
            blockNumber: "0x10"
        )
    }

    func time(_ seconds: TimeInterval) -> Date {
        startedAt.addingTimeInterval(seconds)
    }

    func decideConsumed(
        _ state: inout EvmTransactionMonitorState,
        at seconds: [TimeInterval]
    ) -> [EvmTransactionMonitorState.Decision] {
        seconds.map { state.decide(on: .noReceipt(latestNonce: nonce + 1), at: time($0)) }
    }

    func decodeError(message: String) throws -> JSONRPCError {
        try JSONDecoder().decode(JSONRPCError.self, from: Data("{\"code\":-32000,\"message\":\"\(message)\"}".utf8))
    }
}
