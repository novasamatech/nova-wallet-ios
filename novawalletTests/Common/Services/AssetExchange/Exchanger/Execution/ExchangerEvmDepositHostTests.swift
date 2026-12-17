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

    func testTokenDepositRequiresOneMatchingCreditForTheOrderAmount() throws {
        let setup = try EvmDepositHostTestSetup()
        let native = try setup.request()
        let contract = AccountId(repeating: 1, count: 20)
        let sender = AccountId(repeating: 2, count: 20)
        let other = AccountId(repeating: 4, count: 20)
        let token = AssetModel(
            assetId: 1,
            icon: nil,
            name: nil,
            symbol: "TOKEN",
            precision: 18,
            priceId: nil,
            stakings: nil,
            type: AssetType.evmAsset.rawValue,
            typeExtras: .createFrom(evmContractAddress: contract.toHex(includePrefix: true)),
            buyProviders: nil,
            sellProviders: nil,
            source: .user
        )
        let request = ExchangerDepositRequest(
            chainAsset: ChainAsset(chain: native.chainAsset.chain, asset: token),
            amount: 100,
            recipient: native.recipient,
            feeAsset: native.feeAsset,
            preservesAccount: false
        )
        let transaction = EvmSubmittedTransaction(transactionHash: "0x01", sender: sender, nonce: 7)

        func transfer(
            from: AccountId? = nil,
            to: AccountAddress? = nil,
            emitting: AccountId? = nil,
            amount: Balance = 100
        ) -> ERC20TransferEvent {
            ERC20TransferEvent(
                contract: emitting ?? contract,
                sender: (from ?? sender).toHex(includePrefix: true),
                receiver: to ?? request.recipient,
                amount: amount
            )
        }

        func outcome(_ transfers: [ERC20TransferEvent]?) -> ExchangerDepositOutcome {
            let inclusion = TransactionInclusion(
                blockHash: "0x02",
                blockNumber: 8,
                actualFee: 42,
                transfers: transfers
            )
            return ExchangerEvmDepositHost.outcome(
                for: request,
                submission: .success(transaction),
                tracking: .success(.resolved(.included(inclusion)))
            )
        }

        let match = transfer()
        let wrongRecipient = transfer(to: other.toHex(includePrefix: true))
        let invalid: [[ERC20TransferEvent]?] = [
            nil, [], [wrongRecipient], [transfer(from: other)], [transfer(emitting: other)],
            [transfer(amount: 90)], [transfer(amount: 0)], [match, match]
        ]
        for evidence in invalid {
            guard case let .unconfirmed(hash, _) = outcome(evidence) else {
                return XCTFail("Expected unconfirmed token delivery")
            }
            XCTAssertEqual(hash, transaction.transactionHash)
        }

        guard case let .sent(hash) = outcome([wrongRecipient, match]) else {
            return XCTFail("Missing matching token credit")
        }
        XCTAssertEqual(hash, transaction.transactionHash)
    }

    func testNodePolicyRefusalStillTracksAndWaitsForLocalHash() throws {
        let setup = try EvmDepositHostTestSetup()
        setup.sendError = JSONRPCError(message: "exceeds block gas limit", code: -32000, data: nil)
        guard case let .sent(hash) = try setup.deposit() else {
            return XCTFail("Expected the later inclusion to confirm a native deposit")
        }

        let localHash = try XCTUnwrap(setup.sentData).keccak256().toHex(includePrefix: true)
        XCTAssertEqual(hash, localHash)
        XCTAssertEqual(setup.trackedHashes, [localHash])
        XCTAssertEqual(setup.watchedHash, localHash)
        XCTAssertEqual(try setup.history().map(\.txHash), [localHash])
    }

    func testRefreshFailureNeverBroadcastsOrCreatesHistory() throws {
        let setup = try EvmDepositHostTestSetup()
        let submissionGuard = TransactionSubmissionGuard(
            refreshIfNeeded: { .createWithError(ExchangerOrderVerificationError.notAwaitingDeposit) },
            isValid: {
                XCTFail("Should stop after the failed refresh")
                return true
            }
        )

        guard case .failed(nil, ExchangerOrderVerificationError.notAwaitingDeposit) = try setup.deposit(
            guardedBy: submissionGuard
        ) else {
            return XCTFail("Expected the pre-broadcast verification error")
        }

        XCTAssertNil(setup.sentData)
        XCTAssertTrue(try setup.history().isEmpty)
        XCTAssertEqual(setup.trackedHashes, [])
        XCTAssertNil(setup.watchedHash)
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
        XCTAssertTrue(try setup.history().isEmpty)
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
    var sendError: Error?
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

    func history() throws -> [TransactionHistoryItem] {
        let fetch = historyRepository.fetchAllOperation(with: RepositoryFetchOptions())
        queue.addOperations([fetch], waitUntilFinished: true)
        return try fetch.extractNoCancellableResultData()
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
                    if let error = self.sendError {
                        throw error
                    }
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
