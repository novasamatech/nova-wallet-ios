import XCTest
import Cuckoo
import BigInt
import Operation_iOS
import SubstrateSdk
@testable import novawallet

final class EvmGiftSafetyTests: XCTestCase {
    private let queue = OperationQueue()
    private let account = Data(repeating: 1, count: 20)
    private let recipient = Data(repeating: 2, count: 20)
    private let fee = EvmFeeModel(gasLimit: 10, gasPrice: 3)

    func testInitialBalanceErrorAndMalformedResponseRecoverWithoutReopening() {
        let engine = BalanceEngine()
        let updated = expectation(description: "Subscription recovered")
        let repository = AnyDataProviderRepository(InMemoryDataProviderRepository<AssetBalance>())
        let service = EvmNativeBalanceUpdateService(
            holder: account.toHex(includePrefix: true),
            chainAssetId: makeGift().chainAssetId,
            connection: engine,
            updateHandler: EvmBalanceUpdatePersistentHandler(repository: repository, operationQueue: queue),
            operationQueue: queue,
            workQueue: .global(),
            block: .init(updateDetectedAt: nil, fetchRequestedAt: .latest),
            logger: Logger.shared
        ) { _ in updated.fulfill() }

        service.setup()
        wait(for: [updated], timeout: 10)
        service.throttle()
        XCTAssertEqual(engine.requests, 3)
    }

    func testRollbackRequiresProofBeforeBroadcast() throws {
        let error = BaseOperationError.parentOperationCancelled
        let rejected = try submit(.createWithError(EvmTrackedSubmissionError.beforeBroadcast(error)))
        XCTAssertEqual(rejected.cleanups, [account])
        XCTAssertTrue(rejected.rows.isEmpty)

        let pending = EvmTransactionMonitorError.stillPending(transactionHash: "0x01")
        let reverted = EvmTransactionMonitorSubmission(status: .failure(.init(transactionHash: "0x01")))
        for submission in [CompoundOperationWrapper.createWithResult(reverted),
                           .createWithError(error), .createWithError(pending)] {
            let result = try submit(submission)
            XCTAssertTrue(result.cleanups.isEmpty)
            XCTAssertEqual(result.rows.map(\.status), [.created])
        }

        let substrate = GiftTransferConfirmError.substrateFailure(
            giftAccountId: account,
            underlyingError: FinalExtrinsicStatusError.dropped
        )
        XCTAssertFalse(substrate.canRollback)
        XCTAssertTrue(GiftTransferConfirmError.substrateFailure(giftAccountId: account, underlyingError: nil).canRollback)
    }

    func testDroppedFundingNeverRemovesGiftOrSecret() throws {
        let dropped = EvmTransactionMonitorError.dropped(transactionHash: "0x01")
        for value: BigUInt? in [nil, 0, 1, 400, 500, 501, 1000, 1030] {
            let result = try submit(.createWithError(dropped), balance: value)
            XCTAssertTrue(result.cleanups.isEmpty)
            XCTAssertEqual(result.rows.map(\.giftAccountId), [account])

            if value == nil {
                XCTAssertTrue((result.error as? EvmTransactionMonitorError)?.mayStillLand == true)
            }
        }
    }

    func testSharingAndReclaimUseDifferentReserves() {
        let dynamicFee = EvmFeeModel(
            gasLimit: 21000,
            eip1559: .nova(baseFee: 10_000_000_000, nodeTip: 1_000_000_000)
        )
        let amount: BigUInt = 300_000_000_000_000
        let minimum = amount + dynamicFee.reserve

        func quote(_ balance: BigUInt) -> GiftSpendQuote {
            GiftSpendQuote(amount: amount, balance: balance, fee: dynamicFee, isNative: true)
        }

        XCTAssertTrue(quote(minimum).canShare)
        XCTAssertFalse(quote(minimum - 1).canShare)
        XCTAssertFalse(quote(210_000_000_000_000).canShare)
        XCTAssertEqual(quote(minimum).reclaimAmount, amount)
        XCTAssertEqual(quote(dynamicFee.fee).reclaimAmount, 0)
        XCTAssertEqual(quote(dynamicFee.fee + 1).reclaimAmount, 1)
    }

    func testGlobalWriterUpdatesOwnerRowWhileAnotherWalletIsSelected() throws {
        let factory = AccountRepositoryFactory(storageFacade: UserDataStorageTestFacade())
        let owner = factory.createGiftsRepository(for: "owner")
        let other = factory.createGiftsRepository(for: "other")
        let all = factory.createGiftsRepository(for: nil)
        let gift = makeGift()
        try run(owner.saveOperation({ [gift] }, { [] }))

        for status: GiftModel.Status in [.pending, .claimed] {
            try run(all.saveOperation({ [gift.updating(status: status)] }, { [] }))
            let rows = try run(all.fetchAllOperation(with: .init()))
            XCTAssertEqual(rows.map(\.senderMetaId), ["owner"])
            XCTAssertEqual(try run(owner.fetchAllOperation(with: .init())).map(\.status), [status])
            XCTAssertTrue(try run(other.fetchAllOperation(with: .init())).isEmpty)
        }
    }

    func testPendingReclaimBlocksSharingAndOtherRecipientsAndRejoinsWatch() throws {
        let tracking = MockTransactionTrackingFacadeProtocol()
        let gift = makeGift()
        let key = EvmGiftSpendKey(gift)
        let saved = expectation(description: "Late inclusion reached the status writer")
        let repository = FailingGiftRepository(gift: gift) { saved.fulfill() }
        let coordinator = EvmGiftSpendCoordinator(
            tracking: tracking, operationQueue: queue, repository: AnyDataProviderRepository(repository)
        )
        let hash = "0x01"
        let pending = EvmTransactionMonitorError.stillPending(transactionHash: hash)
        let error = GiftClaimError.giftClaimFailed(claimingAccountId: recipient, underlyingError: pending)
        let waitStarted = expectation(description: "Late waiter attached")
        var resolve: ((Result<TransactionTrackingResult, Error>) -> Void)?

        stub(tracking) { stub in
            stub.track(any()).thenDoNothing()
            stub.createResultWrapper(for: any(), budget: any()).then { trackedKey, budget in
                XCTAssertEqual(trackedKey.transactionHash, hash)
                if budget == 1 { return .createWithResult(.stillPending) }

                return CompoundOperationWrapper(targetOperation: AsyncClosureOperation { callback in
                    resolve = callback
                    waitStarted.fulfill()
                })
            }
        }

        let submission = ClosureOperation<Void> {
            coordinator.didTrack(.init(transactionHash: hash, sender: self.account, nonce: 1), for: key)
            throw error
        }
        let first = try XCTUnwrap(coordinator.perform(
            .reclaim(recipient), for: key, revision: nil, budget: 1, submission: .init(targetOperation: submission)
        ))
        XCTAssertThrowsError(try run(first))
        wait(for: [waitStarted], timeout: Constants.defaultExpectationDuration)
        XCTAssertThrowsError(try coordinator.validateSharing(for: key))

        let other = try XCTUnwrap(coordinator.perform(
            .claim(account), for: key, revision: nil, budget: 1, submission: .createWithResult(())
        ))
        XCTAssertThrowsError(try run(other))
        let retry = try XCTUnwrap(coordinator.perform(
            .reclaim(recipient), for: key, revision: nil, budget: 1, submission: .createWithResult(())
        ))
        XCTAssertThrowsError(try run(retry))
        let inclusion = TransactionInclusion(blockHash: "0x02", blockNumber: 1, actualFee: 1)
        let resolveLate = try XCTUnwrap(resolve)
        resolveLate(.success(.resolved(.included(inclusion))))
        wait(for: [saved], timeout: Constants.defaultExpectationDuration)
        XCTAssertEqual(coordinator.confirmedSpend(for: key), .reclaim(recipient))
        XCTAssertThrowsError(try coordinator.validateSharing(for: key))
    }

    func testFailedClaimNeedsNewQuoteBeforeRetry() throws {
        let key = EvmGiftSpendKey(makeGift())
        let coordinator = makeCoordinator(MockTransactionTrackingFacadeProtocol())
        let failure = GiftClaimError.giftClaimFailed(claimingAccountId: recipient, underlyingError: nil)
        let first = try XCTUnwrap(coordinator.perform(
            .claim(recipient), for: key, revision: nil, budget: 1, submission: .createWithError(failure)
        ))
        XCTAssertThrowsError(try run(first))
        let stale = try XCTUnwrap(coordinator.perform(
            .claim(recipient), for: key, revision: nil, budget: 1, submission: .createWithResult(())
        ))
        XCTAssertThrowsError(try run(stale))

        let retry = try XCTUnwrap(coordinator.perform(
            .claim(recipient),
            for: key,
            revision: coordinator.revision(for: key),
            budget: 1,
            submission: .createWithResult(())
        ))
        try run(retry)
        XCTAssertThrowsError(try coordinator.validateSharing(for: key))
    }
}

private extension EvmGiftSafetyTests {
    func run<T>(_ operation: BaseOperation<T>) throws -> T {
        try run(CompoundOperationWrapper(targetOperation: operation))
    }

    func run<T>(_ wrapper: CompoundOperationWrapper<T>) throws -> T {
        let done = expectation(description: "Operation finished")
        wrapper.targetOperation.completionBlock = { done.fulfill() }
        queue.addOperations(wrapper.allOperations, waitUntilFinished: false)
        wait(for: [done], timeout: Constants.defaultExpectationDuration)

        return try wrapper.targetOperation.extractNoCancellableResultData()
    }

    func makeGift(chainId: ChainModel.Id = "chain") -> GiftModel {
        GiftModel(
            amount: 1000,
            chainAssetId: ChainAssetId(chainId: chainId, assetId: 0),
            status: .created,
            giftAccountId: account,
            creationDate: Date(),
            senderMetaId: "owner"
        )
    }

    func makeCoordinator(_ tracking: TransactionTrackingFacadeProtocol) -> EvmGiftSpendCoordinator {
        EvmGiftSpendCoordinator(
            tracking: tracking,
            operationQueue: queue,
            repository: AnyDataProviderRepository(InMemoryDataProviderRepository<GiftModel>())
        )
    }

    func submit(
        _ result: CompoundOperationWrapper<EvmTransactionMonitorSubmission>,
        balance: BigUInt? = nil
    ) throws -> (rows: [GiftModel], cleanups: [AccountId], error: Error?) {
        let chain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0, isEthereumBased: true)
        let asset = try XCTUnwrap(chain.chainAsset(for: 0))
        let repository = AnyDataProviderRepository(InMemoryDataProviderRepository<GiftModel>())
        let spy = FundingSpy(gift: makeGift(chainId: chain.chainId), result: result, balance: balance)
        let factory = GiftSubmissionFactory(
            giftsRepository: repository,
            giftFactory: spy,
            giftSecretsCleaningFactory: spy,
            persistExtrinsicService: PersistentExtrinsicService(
                repository: AnyDataProviderRepository(InMemoryDataProviderRepository<TransactionHistoryItem>()),
                operationQueue: queue
            ),
            persistenceFilter: AccountTypeExtrinsicPersistenceFilter(),
            eventCenter: MockEventCenterProtocol(),
            chainAsset: asset,
            selectedAccount: AccountGenerator.generateSubstrateChainAccountResponse(for: chain.chainId),
            operationQueue: queue
        )
        let evm = EvmGiftSubmissionFactory(
            submissionFactory: factory,
            signingWrapper: try DummySigner(cryptoType: .ethereumEcdsa),
            chain: chain,
            transactionMonitorFactory: spy,
            transferCommandFactory: EvmTransferCommandFactory(),
            balanceQueryFactory: spy,
            persistsHistory: false,
            operationQueue: queue
        )
        let wrapper = evm.createSubmissionWrapper(
            amount: .concrete(value: 1000), feeDescription: nil, evmFee: fee, transferType: .native
        )

        let submission = Result { try run(wrapper) }
        let rows = try run(repository.fetchAllOperation(with: .init()))
        if case let .failure(error) = submission { return (rows, spy.cleanups, error) }
        return (rows, spy.cleanups, nil)
    }
}

final class FundingSpy: GiftOperationFactoryProtocol, GiftSecretsCleaningProtocol,
    TransactionSubmitMonitorFactoryProtocol, WalletRemoteQueryWrapperFactoryProtocol {
    let gift: GiftModel
    let result: CompoundOperationWrapper<EvmTransactionMonitorSubmission>
    let balance: BigUInt?
    var cleanups: [AccountId] = []
    var submissions = 0

    init(gift: GiftModel, result: CompoundOperationWrapper<EvmTransactionMonitorSubmission>, balance: BigUInt?) {
        self.gift = gift
        self.result = result
        self.balance = balance
    }

    func cleanSecrets(for info: GiftSecretKeyInfo) -> BaseOperation<Void> {
        cleanups.append(info.accountId)
        return .createWithResult(())
    }

    func createGiftWrapper(
        from _: Data?, amount _: BigUInt, chainAsset _: ChainAsset
    ) -> CompoundOperationWrapper<GiftModel> {
        .createWithResult(gift)
    }

    func submitAndMonitorWrapper(
        _: @escaping EvmTransactionBuilderClosure,
        price _: EvmTransactionPrice,
        signer _: SigningWrapperProtocol,
        historyDraft _: @escaping EvmHistoryDraftClosure,
        onTracked _: @escaping (EvmSubmittedTransaction) -> Void
    ) -> CompoundOperationWrapper<EvmTransactionMonitorSubmission> {
        submissions += 1
        return result
    }

    func queryBalance(for accountId: AccountId, chainAsset: ChainAsset) -> CompoundOperationWrapper<AssetBalance> {
        guard let balance else { return .createWithError(JSONRPCOperationError.timeout) }

        return .createWithResult(AssetBalance(
            evmBalance: balance,
            accountId: accountId,
            chainAssetId: chainAsset.chainAssetId
        ))
    }
}

private final class BalanceEngine: TestJSONRPCEngine {
    var requests = 0

    override func callMethod<P: Encodable, T: Decodable>(
        _: String,
        params _: P?,
        options _: JSONRPCOptions,
        completion: ((Result<T, Error>) -> Void)?
    ) throws -> UInt16 {
        requests += 1
        let value = requests == 2 ? "not-a-balance" : "0x42"

        if requests == 1 {
            completion?(.failure(JSONRPCOperationError.timeout))
        } else if let result = value as? T {
            completion?(.success(result))
        }

        return UInt16(requests)
    }
}
