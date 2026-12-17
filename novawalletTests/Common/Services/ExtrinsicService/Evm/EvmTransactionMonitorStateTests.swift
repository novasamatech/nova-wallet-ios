import BigInt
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

    func testReceiptWithStatusOneIsSuccess() {
        var state = makeState()

        let decision = state.decide(on: .receipt(makeReceipt(status: "0x1")), at: time(4))

        XCTAssertEqual(decision, .success(makeReceipt(status: "0x1")))
    }

    func testReceiptWithStatusZeroIsFailure() {
        var state = makeState()

        let decision = state.decide(on: .receipt(makeReceipt(status: "0x0")), at: time(4))

        XCTAssertEqual(decision, .failure(makeReceipt(status: "0x0")))
    }

    func testInvalidEvidenceCannotResolveOrVerifyDrop() {
        var state = makeState()
        let invalid = [
            makeReceipt(status: nil),
            makeReceipt(status: "0x2"),
            makeReceipt(status: "0x1", transaction: blockHash),
            makeReceipt(status: "0x1", transaction: "0x00"),
            makeReceipt(status: "0x1", block: ""),
            makeReceipt(status: "0x1", block: "0x" + String(repeating: "z", count: 64))
        ]

        for receipt in invalid {
            XCTAssertNil(receipt.validated(for: txHash))
            XCTAssertEqual(state.decide(on: .receipt(receipt), at: time(4)), .wait)
            XCTAssertEqual(state.decideVerification(.success(receipt)), .wait)
        }

        let revert = makeReceipt(status: "0x0", transaction: txHash.uppercased())
        XCTAssertEqual(state.decide(on: .receipt(revert), at: time(8)), .failure(revert))
        XCTAssertEqual(state.decideVerification(.success(revert)), .failure(revert))
    }

    func testReceiptWinsOverConsumedNonce() {
        var state = makeState()
        _ = decideConsumed(&state, at: [4, 8, 12, 16, 20, 24, 28, 32, 36])

        let decision = state.decide(on: .receipt(makeReceipt(status: "0x1")), at: time(40))

        XCTAssertEqual(decision, .success(makeReceipt(status: "0x1")))
    }

    func testConsumedNonceVerifiesOnlyAfterFourChecksAndWindow() {
        var fastChecksState = makeState()
        var slowChecksState = makeState()

        let fastChecks = decideConsumed(&fastChecksState, at: [4, 8, 12, 16, 40])
        let slowChecks = decideConsumed(&slowChecksState, at: [4, 40, 44, 48])

        XCTAssertEqual(fastChecks, [.wait, .wait, .wait, .wait, .verifyDropped])
        XCTAssertEqual(slowChecks, [.wait, .wait, .wait, .verifyDropped])
    }

    func testNonceNotConsumedResetsStreak() {
        var resetState = makeState()
        _ = decideConsumed(&resetState, at: [4, 8, 12, 16])
        _ = resetState.decide(on: .noReceipt(latestNonce: nonce), at: time(20))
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

        let unavailable = [12, 16, 20, 24, 28, 32, 36, 40].map { state.decide(on: .unavailable, at: time($0)) }
        let consumed = decideConsumed(&state, at: [44, 48])

        XCTAssertEqual(unavailable, Array(repeating: .wait, count: 8))
        XCTAssertEqual(consumed, [.wait, .verifyDropped])
    }

    func testConsumedNonceFinishesDroppedRuleAfterDeadline() {
        var state = makeState(nonce: nonce, deadline: 86400)

        let decisions = decideConsumed(&state, at: [90000, 90040, 90080, 90120])

        XCTAssertEqual(decisions, [.wait, .wait, .wait, .verifyDropped])
    }

    func testOnlyRecoveredRowsYoungerThanADayAreDecidedDropped() {
        let oldNonce = EvmTransactionTracker.watchedNonce(from: nonce, mode: .recovered(rowAge: 86400))
        let youngNonce = EvmTransactionTracker.watchedNonce(from: nonce, mode: .recovered(rowAge: 60))
        var oldRow = makeState(nonce: oldNonce, deadline: 86400)
        var youngRow = makeState(nonce: youngNonce, deadline: 86400)

        let oldDecisions = decideConsumed(&oldRow, at: [86400, 86440, 86480, 86520])
        let youngDecisions = decideConsumed(&youngRow, at: [60, 100, 140, 180])

        XCTAssertEqual(oldDecisions, Array(repeating: .stillPending, count: 4))
        XCTAssertEqual(youngDecisions, [.wait, .wait, .wait, .verifyDropped])
    }

    func testVerificationWithStatusOneIsSuccess() {
        let decision = makeState().decideVerification(.success(makeReceipt(status: "0x1")))

        XCTAssertEqual(decision, .success(makeReceipt(status: "0x1")))
    }

    func testVerificationWithStatusZeroIsFailure() {
        let decision = makeState().decideVerification(.success(makeReceipt(status: "0x0")))

        XCTAssertEqual(decision, .failure(makeReceipt(status: "0x0")))
    }

    func testVerificationWithoutReceiptIsDropped() {
        XCTAssertEqual(makeState().decideVerification(.success(nil)), .dropped)
    }

    func testVerificationErrorKeepsWaiting() {
        XCTAssertEqual(makeState().decideVerification(.failure(CommonError.undefined)), .wait)
    }

    func testBudgetEndsAsStillPending() {
        var state = makeState()

        let decision = state.decide(on: .noReceipt(latestNonce: nonce), at: time(120))

        XCTAssertEqual(decision, .stillPending)
    }

    func testReceiptWinsOverBudget() {
        var state = makeState()

        let decision = state.decide(on: .receipt(makeReceipt(status: "0x1")), at: time(130))

        XCTAssertEqual(decision, .success(makeReceipt(status: "0x1")))
    }

    func testTimingFallsBackToTwelveSecondBlocks() {
        let chain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0, isEthereumBased: true)

        let timing = EvmTransactionMonitorTiming(chain: chain)

        XCTAssertEqual(timing.pollInterval, 4)
        XCTAssertEqual(timing.waitBudget, 120)
        XCTAssertEqual(timing.droppedWindow, 36)
        XCTAssertEqual(timing.minHeadCheckSpacing, 2)
    }

    func testUnknownNonceOnlyEndsOnAnAvailableNullAtRecoveryDeadline() {
        var state = makeState(nonce: nil, deadline: 86400)
        XCTAssertEqual(state.decide(on: .noReceipt(latestNonce: nil), at: time(86399)), .wait)
        XCTAssertEqual(state.decide(on: .unavailable, at: time(86400)), .wait)
        XCTAssertEqual(state.decide(on: .receipt(makeReceipt(status: nil)), at: time(86401)), .wait)
        XCTAssertEqual(state.decide(on: .noReceipt(latestNonce: nil), at: time(86402)), .stillPending)
    }

    func testNodePolicyRefusalsCannotExcludeEarlierAcceptance() throws {
        for message in [
            "transaction underpriced",
            "exceeds block gas limit",
            "max fee per gas less than block base fee",
            "base fee higher than max fee per gas",
            "exceeds the configured cap",
            "oversized data"
        ] {
            XCTAssertFalse(try decodeError(message: message).isDefinitiveEvmSendRejection)
        }

        for message in ["invalid signature", "max priority fee per gas higher than max fee per gas"] {
            XCTAssertTrue(try decodeError(message: message).isDefinitiveEvmSendRejection)
        }
    }

    func testAlreadyKnownIsNotDefinitive() throws {
        XCTAssertFalse(try decodeError(message: "already known").isDefinitiveEvmSendRejection)
    }

    func testReplacementUnderpricedIsNotDefinitive() throws {
        XCTAssertFalse(try decodeError(message: "replacement transaction underpriced").isDefinitiveEvmSendRejection)
    }

    func testInsufficientFundsIsNotDefinitive() throws {
        let message = "insufficient funds for gas * price + value: balance 0, tx cost 21000"

        XCTAssertFalse(try decodeError(message: message).isDefinitiveEvmSendRejection)
    }

    func testUnknownMessageIsNotDefinitive() throws {
        XCTAssertFalse(try decodeError(message: "request timed out upstream").isDefinitiveEvmSendRejection)
    }
}

private extension EvmTransactionMonitorStateTests {
    func makeState() -> EvmTransactionMonitorState {
        makeState(nonce: nonce, deadline: timing.waitBudget)
    }

    func makeState(nonce: BigUInt?, deadline: TimeInterval) -> EvmTransactionMonitorState {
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
