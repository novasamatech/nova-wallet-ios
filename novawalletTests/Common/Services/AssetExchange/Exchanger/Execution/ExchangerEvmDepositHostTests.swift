import BigInt
import Cuckoo
import Operation_iOS
import SubstrateSdk
import XCTest
@testable import novawallet

final class ExchangerEvmDepositHostTests: XCTestCase {
    func testStillPendingDepositIsHandedOffWithItsHash() {
        let outcome = ExchangerEvmDepositHost.outcome(
            submission: .success(EvmSubmittedTransaction(transactionHash: "0x01", sender: Data(), nonce: 7)),
            tracking: .success(.stillPending)
        )

        guard case let .unconfirmed(txHash, _) = outcome else {
            return XCTFail("Expected an unconfirmed deposit")
        }

        XCTAssertEqual(txHash, "0x01")
    }

    func testDepositDroppedForAConsumedNonceFails() {
        let outcome = ExchangerEvmDepositHost.outcome(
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
        let submissionGuard = TransactionSubmissionGuard(refreshIfNeeded: { .createWithResult(()) }) {
            checks += 1
            return checks == 1
        }

        guard case .failed(nil, is TransactionSubmissionGuard.Rejected) = try setup.deposit(guardedBy: submissionGuard) else {
            return XCTFail("Expected rejection before broadcast")
        }

        XCTAssertNil(setup.sentData)
        XCTAssertNil(setup.watchedHash)
    }

    func testGasRevertForActualRecipientStopsBeforeAuthorizationAndBroadcast() throws {
        let setup = try EvmDepositHostTestSetup(gasReverts: true)
        let submissionGuard = TransactionSubmissionGuard(refreshIfNeeded: {
            XCTFail("Unexpected signed transaction")
            return .createWithResult(())
        }, isValid: { true })

        guard case .failed(nil, is JSONRPCError) = try setup.deposit(guardedBy: submissionGuard) else {
            return XCTFail("Expected the gas estimation error")
        }

        XCTAssertNil(setup.sentData)
        XCTAssertNil(setup.watchedHash)
    }

    func testDepositWatchesTheLocalHashWhenTheNodeAnswersAnother() throws {
        let setup = try EvmDepositHostTestSetup(nodeAnsweredHash: "0x" + String(repeating: "ab", count: 32))

        try setup.deposit()

        let localHash = try XCTUnwrap(setup.sentData).keccak256().toHex(includePrefix: true)

        XCTAssertEqual(setup.watchedHash, localHash)
    }
}

private final class EvmDepositHostTestSetup {
    private(set) var sentData: Data?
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
        let gasLimitProvider: EvmGasLimitProviderProtocol
        if gasReverts {
            let error = JSONRPCError(message: "execution reverted", code: 3, data: nil)
            stub(operationFactory) { stub in
                when(stub.createGasLimitOperation(for: any())).thenReturn(.createWithError(error))
            }
            gasLimitProvider = EvmDefaultGasLimitProvider(operationFactory: operationFactory)
        } else {
            gasLimitProvider = EvmConstantGasLimitProvider(value: 21000)
        }

        let transactionService = EvmTransactionService(
            accountId: accountId,
            operationFactory: operationFactory,
            maxPriorityGasPriceProvider: nil,
            defaultGasPriceProvider: EvmConstantGasPriceProvider(value: 1),
            gasLimitProvider: gasLimitProvider,
            nonceProvider: EvmConstantNonceProvider(value: 7),
            chain: chain,
            operationQueue: queue,
            trustsNodeAnswers: false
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

        stubCollaborators(nodeAnsweredHash: nodeAnsweredHash)
    }

    @discardableResult
    func deposit(
        guardedBy submissionGuard: TransactionSubmissionGuard = .init(
            refreshIfNeeded: { .createWithResult(()) },
            isValid: { true }
        )
    ) throws -> ExchangerDepositOutcome {
        let chainAsset = ChainAsset(chain: chain, asset: chain.utilityAsset()!)
        let request = ExchangerDepositRequest(
            chainAsset: chainAsset,
            amount: 1_000_000,
            recipient: try Data.random(of: 20)!.toAddress(using: chain.chainFormat),
            feeAsset: chainAsset.chainAssetId,
            preservesAccount: false
        )

        let wrapper = host.createDepositWrapper(for: request, submissionGuard: submissionGuard)

        queue.addOperations(wrapper.allOperations, waitUntilFinished: true)

        return try wrapper.targetOperation.extractNoCancellableResultData()
    }

    private func stubCollaborators(nodeAnsweredHash: String?) {
        stub(operationFactory) { stub in
            when(stub.createSendTransactionOperation(for: any())).then { [unowned self] dataClosure in
                ClosureOperation<String> {
                    let data = try dataClosure()
                    self.record { self.sentData = data }
                    return try nodeAnsweredHash ?? data.keccak256().toHex(includePrefix: true)
                }
            }
        }

        stub(trackingFacade) { stub in
            when(stub.track(any())).then { request in
                TransactionTrackingHandle(key: request.key)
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
