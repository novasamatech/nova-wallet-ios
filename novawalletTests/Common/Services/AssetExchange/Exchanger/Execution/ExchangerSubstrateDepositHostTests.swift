import XCTest
import Cuckoo
import Operation_iOS
import SubstrateSdk
@testable import novawallet

final class ExchangerSubstrateDepositHostTests: XCTestCase {
    func testDroppedDepositIsHandedOffWithItsHash() {
        let outcome = ExchangerSubstrateDepositHost.outcome(
            hash: .success("0x01"),
            monitor: .failure(FinalExtrinsicStatusError.dropped)
        )

        guard case let .unconfirmed(txHash, reason) = outcome else {
            return XCTFail("Expected an unconfirmed deposit")
        }

        XCTAssertEqual(txHash, "0x01")
        XCTAssertTrue(reason is FinalExtrinsicStatusError)
    }

    func testDepositRejectedBeforeSubmissionFailsWithoutHash() {
        let outcome = ExchangerSubstrateDepositHost.outcome(
            hash: .failure(HardwareSigningError.signingCancelled),
            monitor: nil
        )

        guard case let .failed(txHash, _) = outcome else {
            return XCTFail("Expected a failed deposit")
        }

        XCTAssertNil(txHash)
    }

    func testFailedVerificationDoesNotStartSubmissionMonitor() throws {
        let setup = try SubstrateDepositTestSetup(monitor: { .createWithError(CommonError.dataCorruption) })
        let submissionGuard = TransactionSubmissionGuard(
            refreshIfNeeded: { .createWithError(ExchangerApiError.serviceUnavailable) },
            isValid: { true }
        )

        guard case .failed(nil, _) = try setup.deposit(guardedBy: submissionGuard) else {
            return XCTFail("Expected rejection before submission")
        }

        XCTAssertTrue(setup.events.isEmpty)
    }

    func testRejectionAtTheSendBoundaryIsNotAnUnconfirmedDeposit() {
        let outcome = ExchangerSubstrateDepositHost.outcome(
            hash: .success("0x01"),
            monitor: .failure(TransactionSubmissionGuard.Rejected())
        )

        guard case .failed(nil, _) = outcome else {
            return XCTFail("No transaction was sent")
        }
    }

    func testAlreadyImportedAnswerAfterTheSendIsHandedOffWithItsHash() throws {
        let alreadyImported = JSONRPCError(message: "Transaction Already Imported", code: 1013, data: nil)
        let setup = try SubstrateDepositTestSetup(monitor: { .createWithError(alreadyImported) })

        guard case let .unconfirmed(txHash, _) = try setup.deposit() else {
            return XCTFail("Expected an unconfirmed deposit")
        }

        XCTAssertEqual(txHash, setup.signedHash)
        XCTAssertEqual(setup.events, ["send"])
    }
}

private final class SubstrateDepositTestSetup {
    let signedHash: String
    private(set) var events: [String] = []
    private let mutex = NSLock()
    private let queue = OperationQueue()
    private let monitorFactory = MockExtrinsicSubmitMonitorFactoryProtocol()
    private let request: ExchangerDepositRequest
    private let host: ExchangerSubstrateDepositHost

    init(monitor: @escaping () -> CompoundOperationWrapper<ExtrinsicMonitorSubmission>) throws {
        let chain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0, assetPresicion: 10)

        signedHash = try Data(repeating: 7, count: 32).blake2b32().toHex(includePrefix: true)

        request = try ExchangerDepositRequest(
            chainAsset: chain.utilityChainAsset()!,
            amount: 125_000_000_000,
            recipient: Data.random(of: 32)!.toAddress(using: chain.chainFormat),
            feeAsset: chain.utilityChainAssetId()!,
            preservesAccount: true
        )

        host = try ExchangerSubstrateDepositHost(
            senderAccount: AccountGenerator.generateSubstrateChainAccountResponse(for: chain.chainId),
            extrinsicOperationFactory: ExtrinsicOperationFactoryStub(),
            submissionMonitorFactory: monitorFactory,
            signingWrapper: DummySigner(cryptoType: .sr25519),
            runtimeService: MockRuntimeProviderProtocol().applyDefault(for: chain.chainId),
            assetStorageInfoFactory: AssetStorageInfoOperationFactory(
                chainRegistry: MockChainRegistryProtocol(),
                operationQueue: queue
            ),
            operationQueue: queue
        )

        stub(monitorFactory) { stub in
            when(stub.submitAndMonitorWrapper(builtExtrinsic: any(), matchingEvents: any(), completingOn: any()))
                .then { [unowned self] _, _, _ in
                    log("send")
                    return monitor()
                }
        }
    }

    func deposit(
        guardedBy submissionGuard: TransactionSubmissionGuard = .init(
            refreshIfNeeded: { .createWithResult(()) },
            isValid: { true }
        )
    ) throws -> ExchangerDepositOutcome {
        let wrapper = host.createDepositWrapper(for: request, submissionGuard: submissionGuard)

        let finished = XCTestExpectation(description: "Deposit finished")
        wrapper.targetOperation.completionBlock = { finished.fulfill() }

        queue.addOperations(wrapper.allOperations, waitUntilFinished: false)

        XCTAssertEqual(XCTWaiter.wait(for: [finished], timeout: 10), .completed)

        return try wrapper.targetOperation.extractNoCancellableResultData()
    }

    private func log(_ event: String) {
        mutex.lock()
        events.append(event)
        mutex.unlock()
    }
}
