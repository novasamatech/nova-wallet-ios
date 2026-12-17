import BigInt
import Cuckoo
import Operation_iOS
import SubstrateSdk
import XCTest
@testable import novawallet

final class ExchangerEvmDepositHostTests: XCTestCase {
    func testStillPendingDepositIsHandedOffWithItsHash() throws {
        let outcome = ExchangerEvmDepositHost.outcome(
            for: try EvmDepositHostTestSetup().request(),
            submission: .success(EvmSubmittedTransaction(transactionHash: "0x01", sender: Data(), nonce: 7)),
            tracking: .success(.stillPending)
        )

        guard case let .unconfirmed(txHash, _) = outcome else {
            return XCTFail("Expected an unconfirmed deposit")
        }

        XCTAssertEqual(txHash, "0x01")
    }

    func testDepositDroppedForAConsumedNonceFails() throws {
        let outcome = ExchangerEvmDepositHost.outcome(
            for: try EvmDepositHostTestSetup().request(),
            submission: .success(EvmSubmittedTransaction(transactionHash: "0x01", sender: Data(), nonce: 7)),
            tracking: .success(.resolved(.dropped(.nonceConsumed)))
        )

        guard case let .failed(txHash, _) = outcome else {
            return XCTFail("Expected a failed deposit")
        }

        XCTAssertEqual(txHash, "0x01")
    }

    func testRejectionAfterVerificationNeverBroadcastsOrTracksLocalHash() throws {
        let setup = try EvmDepositHostTestSetup()
        var checks = 0
        let submissionGuard = TransactionSubmissionGuard(
            refreshIfNeeded: { .createWithResult(()) },
            isValid: {
                checks += 1
                return checks == 1
            }
        )

        let outcome = try setup.deposit(guardedBy: submissionGuard)
        guard case .failed(nil, is TransactionSubmissionGuard.Rejected) = outcome else {
            return XCTFail("Expected rejection before broadcast")
        }

        XCTAssertEqual(checks, 2)
        XCTAssertNil(setup.sentData)
        XCTAssertEqual(setup.trackedHashes, [])
        XCTAssertNil(setup.watchedHash)
    }

    func testGasRevertForActualRecipientStopsBeforeAuthorizationAndBroadcast() throws {
        let setup = try EvmDepositHostTestSetup(gasReverts: true)
        let submissionGuard = TransactionSubmissionGuard(refreshIfNeeded: {
            XCTFail("Unexpected signed transaction")
            return .createWithResult(())
        }, isValid: {
            XCTFail("Unexpected authorization check")
            return false
        })

        guard case .failed(nil, is JSONRPCError) = try setup.deposit(guardedBy: submissionGuard) else {
            return XCTFail("Expected the gas estimation error")
        }

        XCTAssertEqual(setup.gasTransactions.map(\.to), [setup.recipient])
        let value = try XCTUnwrap(setup.gasTransactions.first?.value)
        XCTAssertEqual(BigUInt.fromHexString(value), 1_000_000)
        XCTAssertNil(setup.sentData)
        XCTAssertEqual(setup.trackedHashes, [])
        XCTAssertNil(setup.watchedHash)
    }

    func testDepositWatchesTheLocalHashWhenTheNodeAnswersAnother() throws {
        let setup = try EvmDepositHostTestSetup(nodeAnsweredHash: "0x" + String(repeating: "ab", count: 32))

        guard case let .sent(txHash) = try setup.deposit() else {
            return XCTFail("Expected a sent deposit")
        }

        let localHash = try XCTUnwrap(setup.sentData).keccak256().toHex(includePrefix: true)

        XCTAssertEqual(setup.trackedHashes, [localHash])
        XCTAssertEqual(setup.watchedHash, localHash)
        XCTAssertEqual(txHash, localHash)
    }
}

private final class EvmDepositHostTestSetup {
    let recipient = AccountId(repeating: 3, count: 20).toHex(includePrefix: true)
    private(set) var gasTransactions: [EthereumTransaction] = []
    private(set) var sentData: Data?
    private(set) var trackedHashes: [String] = []
    private(set) var watchedHash: String?
    private let mutex = NSLock()
    private let queue = OperationQueue()
    private let operationFactory = MockEthereumOperationFactoryProtocol()
    private let trackingFacade = MockTransactionTrackingFacadeProtocol()
    private let chain = ChainModelGenerator.generateChain(
        assets: [ChainModelGenerator.generateAssetWithId(0, assetPresicion: 18, type: .evmNative)],
        addressPrefix: 1,
        hasSubstrateRuntime: false,
        isEthereumBased: true
    )
    private let historyRepository = SubstrateRepositoryFactory(storageFacade: SubstrateStorageTestFacade())
        .createTxRepository()
    private let host: ExchangerEvmDepositHost

    init(nodeAnsweredHash: String? = nil, gasReverts: Bool = false) throws {
        let accountId = Data.random(of: 20)!

        let transactionService = EvmTransactionService(
            accountId: accountId,
            operationFactory: operationFactory,
            maxPriorityGasPriceProvider: nil,
            defaultGasPriceProvider: EvmLegacyGasPriceProvider(operationFactory: operationFactory),
            gasLimitProvider: EvmDefaultGasLimitProvider(operationFactory: operationFactory),
            nonceProvider: EvmConstantNonceProvider(value: 7),
            chain: chain,
            operationQueue: queue
        )

        host = ExchangerEvmDepositHost(
            senderAccount: ChainAccountResponse(
                metaId: UUID().uuidString,
                chainId: chain.chainId,
                accountId: accountId,
                publicKey: accountId,
                name: "Deposit Test",
                cryptoType: .ethereumEcdsa,
                addressPrefix: chain.addressPrefix,
                isEthereumBased: true,
                isChainAccount: false,
                type: .secrets
            ),
            chain: chain,
            transactionService: transactionService,
            trackedSubmissionFactory: EvmTrackedSubmissionFactory(
                chain: chain,
                submissionService: transactionService,
                trackingFacade: trackingFacade,
                historyRepository: historyRepository,
                operationQueue: queue
            ),
            trackingFacade: trackingFacade,
            signingWrapper: try DummySigner(cryptoType: .ethereumEcdsa),
            persistenceFilter: AccountTypeExtrinsicPersistenceFilter(),
            operationQueue: queue
        )

        stubCollaborators(nodeAnsweredHash: nodeAnsweredHash, gasReverts: gasReverts)
    }

    func deposit(
        guardedBy submissionGuard: TransactionSubmissionGuard = .init(
            refreshIfNeeded: { .createWithResult(()) },
            isValid: { true }
        )
    ) throws -> ExchangerDepositOutcome {
        let wrapper = try host.createDepositWrapper(for: request(), submissionGuard: submissionGuard)

        queue.addOperations(wrapper.allOperations, waitUntilFinished: true)

        return try wrapper.targetOperation.extractNoCancellableResultData()
    }

    func request() throws -> ExchangerDepositRequest {
        let chainAsset = try XCTUnwrap(chain.utilityChainAsset())
        return ExchangerDepositRequest(
            chainAsset: chainAsset,
            amount: 1_000_000,
            recipient: recipient,
            feeAsset: chainAsset.chainAssetId,
            preservesAccount: false
        )
    }

    private func stubCollaborators(nodeAnsweredHash: String?, gasReverts: Bool) {
        stub(operationFactory) { stub in
            when(stub.createGasPriceOperation()).thenReturn(.createWithResult(HexCodable(wrappedValue: 1)))
            when(stub.createGasLimitOperation(for: any())).then { [unowned self] transaction in
                record { gasTransactions.append(transaction) }

                if gasReverts, transaction.to == recipient {
                    return .createWithError(JSONRPCError(message: "execution reverted", code: 3, data: nil))
                }

                return .createWithResult(HexCodable(wrappedValue: 21000))
            }
            when(stub.createSendTransactionOperation(for: any())).then { [unowned self] dataClosure in
                ClosureOperation<String> {
                    let data = try dataClosure()
                    self.record { self.sentData = data }
                    return try nodeAnsweredHash ?? data.keccak256().toHex(includePrefix: true)
                }
            }
        }

        stub(trackingFacade) { stub in
            when(stub.track(any())).then { [unowned self] request in
                record { trackedHashes.append(request.key.transactionHash) }
            }
            when(stub.createResultWrapper(for: any(), budget: any())).then { [unowned self] key, _ in
                record { watchedHash = key.transactionHash }
                let inclusion = TransactionInclusion(blockHash: "0x01", blockNumber: 1, actualFee: nil)
                return .createWithResult(.resolved(.included(inclusion)))
            }
        }
    }

    private func record(_ change: () -> Void) {
        mutex.lock()
        change()
        mutex.unlock()
    }
}
