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
        let setup = try SubstrateDepositTestSetup()
        let submissionGuard = TransactionSubmissionGuard(
            refreshIfNeeded: { .createWithError(ExchangerApiError.serviceUnavailable) },
            isValid: { true }
        )

        guard case let .failed(nil, error) = try setup.deposit(guardedBy: submissionGuard) else {
            return XCTFail("Expected rejection before submission")
        }

        XCTAssertEqual(error as? ExchangerApiError, .serviceUnavailable)
        XCTAssertEqual(setup.monitorStarts, 0)
        XCTAssertTrue(setup.connection.subscriptions.isEmpty)
    }

    func testRejectionAtTheSendBoundaryIsNotAnUnconfirmedDeposit() throws {
        let setup = try SubstrateDepositTestSetup(preservesAccount: false)
        var checks = 0
        let submissionGuard = TransactionSubmissionGuard(
            refreshIfNeeded: { .createWithResult(()) },
            isValid: { [weak setup] in
                checks += 1
                return setup?.monitorStarts == 0
            }
        )

        let outcome = try setup.deposit(guardedBy: submissionGuard)
        guard case .failed(nil, is TransactionSubmissionGuard.Rejected) = outcome else {
            return XCTFail("Expected rejection before sending")
        }

        XCTAssertEqual(checks, 2)
        XCTAssertEqual(setup.monitorStarts, 1)
        XCTAssertTrue(setup.connection.subscriptions.isEmpty)
        XCTAssertEqual(setup.builder.addedCalls, [.transfer])
    }

    func testAlreadyImportedAnswerAfterTheSendIsHandedOffWithItsHash() throws {
        let setup = try SubstrateDepositTestSetup()

        guard case let .unconfirmed(txHash, error) = try setup.deposit() else {
            return XCTFail("Expected an unconfirmed deposit")
        }

        XCTAssertEqual((error as? JSONRPCError)?.code, 1013)
        XCTAssertEqual(txHash, setup.signedHash)
        XCTAssertEqual(setup.monitorStarts, 1)
        XCTAssertEqual(setup.connection.subscriptions, [RPCMethod.submitAndWatchExtrinsic])
        XCTAssertEqual(setup.builder.addedCalls, [.transferKeepAlive])
        let transfer = try XCTUnwrap(setup.builder.addedCallArgs.first as? TransferCall)
        XCTAssertEqual(transfer.dest.accountId, setup.recipient)
        XCTAssertEqual(transfer.value, 125_000_000_000)
    }
}

private final class SubstrateDepositTestSetup {
    let signedHash: String
    let recipient = AccountId(repeating: 3, count: 32)
    let builder = RecordingExtrinsicBuilder()
    let connection = DepositTestConnection()
    private(set) var monitorStarts = 0
    private let queue = OperationQueue()
    private let monitorFactory = MockExtrinsicSubmitMonitorFactoryProtocol()
    private let request: ExchangerDepositRequest
    private let host: ExchangerSubstrateDepositHost

    init(preservesAccount: Bool = true) throws {
        let chain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0, assetPresicion: 10)
        let sender = AccountGenerator.generateSubstrateChainAccountResponse(for: chain.chainId)
        let runtime = MockRuntimeProviderProtocol().applyDefault(for: chain.chainId)
        let factory = ExtrinsicServiceFactory(
            runtimeRegistry: runtime,
            engine: connection,
            operationQueue: queue,
            userStorageFacade: UserDataStorageTestFacade(),
            substrateStorageFacade: SubstrateStorageTestFacade()
        )
        let service = factory.createService(account: sender, chain: chain)
        let monitor = factory.createExtrinsicSubmissionMonitor(with: service)

        signedHash = try Data(repeating: 7, count: 32).blake2b32().toHex(includePrefix: true)

        request = try ExchangerDepositRequest(
            chainAsset: chain.utilityChainAsset()!,
            amount: 125_000_000_000,
            recipient: recipient.toAddress(using: chain.chainFormat),
            feeAsset: chain.utilityChainAssetId()!,
            preservesAccount: preservesAccount
        )

        host = try ExchangerSubstrateDepositHost(
            senderAccount: sender,
            extrinsicOperationFactory: ExtrinsicOperationFactoryStub(builder: builder),
            submissionMonitorFactory: monitorFactory,
            signingWrapper: DummySigner(cryptoType: .sr25519),
            runtimeService: runtime,
            assetStorageInfoFactory: AssetStorageInfoOperationFactory(
                chainRegistry: MockChainRegistryProtocol(),
                operationQueue: queue
            ),
            operationQueue: queue
        )

        stub(monitorFactory) { stub in
            when(stub.submitAndMonitorWrapper(builtExtrinsic: any(), matchingEvents: any(), completingOn: any()))
                .then { [unowned self] built, events, completion in
                    monitorStarts += 1
                    return monitor.submitAndMonitorWrapper(
                        builtExtrinsic: built,
                        matchingEvents: events,
                        completingOn: completion
                    )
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
}

private final class DepositTestConnection: TestJSONRPCEngine {
    private(set) var subscriptions: [String] = []

    override func subscribe<P: Encodable, T: Decodable>(
        _ method: String,
        params _: P?,
        unsubscribeMethod _: String,
        updateClosure _: @escaping (T) -> Void,
        failureClosure _: @escaping (Error, Bool) -> Void
    ) throws -> UInt16 {
        subscriptions.append(method)
        throw JSONRPCError(message: "Transaction Already Imported", code: 1013, data: nil)
    }
}
