import XCTest
import Cuckoo
import CoreData
import BigInt
import Operation_iOS
import SubstrateSdk
@testable import novawallet

final class EvmGiftSafetyTests: XCTestCase {
    private let queue = OperationQueue()
    private let account = Data(repeating: 1, count: 20)
    private let recipient = Data(repeating: 2, count: 20)
    private let trackedHash = "0x01"
    private let fee = EvmFeeModel(gasLimit: 10, gasPrice: 3)

    func testRollbackRequiresProofBeforeBroadcast() throws {
        let error = BaseOperationError.parentOperationCancelled
        let rejected = try submit(.createWithError(EvmTrackedSubmissionError.beforeBroadcast(error)))
        XCTAssertEqual(rejected.cleanups, [account])
        XCTAssertTrue(rejected.rows.isEmpty)

        let pending = EvmTransactionMonitorError.stillPending(transactionHash: trackedHash)
        let reverted = EvmTransactionMonitorSubmission(status: .failure(.init(transactionHash: trackedHash)))
        let cases: [(String, CompoundOperationWrapper<EvmTransactionMonitorSubmission>)] = [
            ("reverted", .createWithResult(reverted)),
            ("bare cancellation", .createWithError(error)),
            ("pending", .createWithError(pending))
        ]
        for (label, submission) in cases {
            let result = try submit(submission)
            XCTAssertTrue(result.cleanups.isEmpty, label)
            XCTAssertEqual(result.rows.map(\.status), [.created], label)
        }

        let substrate = GiftTransferConfirmError.substrateFailure(
            giftAccountId: account,
            underlyingError: FinalExtrinsicStatusError.dropped
        )
        XCTAssertFalse(substrate.canRollback)
        XCTAssertTrue(GiftTransferConfirmError.substrateFailure(giftAccountId: account, underlyingError: nil).canRollback)
    }

    func testDroppedFundingNeverRemovesGiftOrSecret() throws {
        let dropped = EvmTransactionMonitorError.dropped(transactionHash: trackedHash)
        for value: BigUInt? in [nil, 0, 500, 501] {
            let label = value.map { "balance \($0)" } ?? "balance unavailable"
            let result = try submit(.createWithError(dropped), balance: value)
            XCTAssertTrue(result.cleanups.isEmpty, label)
            XCTAssertEqual(result.rows.map(\.giftAccountId), [account], label)
            XCTAssertEqual(result.rows.map(\.status), [value == 501 ? .pending : .created], label)

            switch (value, result.error as? EvmTransactionMonitorError) {
            case (nil, let .stillPending(transactionHash)), let (0, .dropped(transactionHash)),
                 let (500, .dropped(transactionHash)):
                XCTAssertEqual(transactionHash, trackedHash, label)
            case (501, _):
                XCTAssertNil(result.error, label)
            default:
                XCTFail("Unexpected funding outcome for \(label), got \(String(describing: result.error))")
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
        XCTAssertEqual(quote(minimum).reclaimAmount, amount)
        XCTAssertEqual(quote(dynamicFee.fee).reclaimAmount, 0)
        XCTAssertEqual(quote(dynamicFee.fee + 1).reclaimAmount, 1)
    }

    func testLateReclaimThroughGlobalRepositoryIsVisibleOnlyToOwner() throws {
        let factory = AccountRepositoryFactory(storageFacade: UserDataStorageTestFacade())
        let owner = factory.createGiftsRepository(for: "owner")
        let other = factory.createGiftsRepository(for: "other")
        let all = factory.createGiftsRepository(for: nil)
        let gift = makeGift().updating(status: .pending)
        try run(owner.saveOperation({ [gift] }, { [] }))

        let tracking = MockTransactionTrackingFacadeProtocol()
        let coordinator = EvmGiftSpendCoordinator(tracking: tracking, operationQueue: queue, repository: all)
        let include = try startPendingReclaim(coordinator, tracking: tracking, key: EvmGiftSpendKey(gift))
        let saved = expectation(forNotification: .NSManagedObjectContextDidSave, object: nil) { notification in
            let updates = notification.userInfo?[NSUpdatedObjectsKey] as? Set<NSManagedObject>
            return updates?.compactMap { $0 as? CDGift }.contains {
                $0.identifier == gift.identifier && $0.status == GiftModel.Status.reclaimed.rawValue
            } == true
        }
        include()
        wait(for: [saved], timeout: Constants.defaultExpectationDuration)

        let rows = try run(all.fetchAllOperation(with: .init()))
        XCTAssertEqual(rows.map(\.senderMetaId), ["owner"])
        XCTAssertEqual(try run(owner.fetchAllOperation(with: .init())), [gift.updating(status: .reclaimed)])
        XCTAssertTrue(try run(other.fetchAllOperation(with: .init())).isEmpty)
    }

    func testPendingReclaimBlocksSharingAndOtherRecipientsAndRejoinsWatch() throws {
        let tracking = MockTransactionTrackingFacadeProtocol()
        let gift = makeGift()
        let key = EvmGiftSpendKey(gift)
        let failedSave = expectation(description: "Late reclaim status write failed")
        let repository = FailingGiftRepository(gift: gift) { failedSave.fulfill() }
        let coordinator = EvmGiftSpendCoordinator(
            tracking: tracking, operationQueue: queue, repository: AnyDataProviderRepository(repository)
        )
        let include = try startPendingReclaim(coordinator, tracking: tracking, key: key)
        XCTAssertThrowsError(try coordinator.validateSharing(for: key)) {
            XCTAssertEqual($0 as? EvmGiftSpendError, .pending)
        }

        for spend in [EvmGiftSpend.claim(recipient), .reclaim(account)] {
            let competing = try XCTUnwrap(coordinator.perform(
                spend, for: key, revision: nil, budget: 1, submission: .createWithResult(())
            ))
            XCTAssertThrowsError(try run(competing), "\(spend)") {
                XCTAssertEqual($0 as? EvmGiftSpendError, .pending, "\(spend)")
            }
        }

        let retry = try XCTUnwrap(coordinator.perform(
            .reclaim(recipient), for: key, revision: nil, budget: 1, submission: .createWithResult(())
        ))
        XCTAssertThrowsError(try run(retry)) { error in
            guard case let GiftClaimError.giftClaimFailed(_, underlying) = error,
                  case let .stillPending(transactionHash) = underlying as? EvmTransactionMonitorError else {
                return XCTFail("Expected wrapped pending result, got \(error)")
            }
            XCTAssertEqual(transactionHash, trackedHash)
        }
        let trackedKey = TransactionTrackingKey(chainId: key.chainId, transactionHash: trackedHash)
        verify(tracking, times(1)).createResultWrapper(for: equal(to: trackedKey), budget: equal(to: TimeInterval(1)))
        include()
        wait(for: [failedSave], timeout: Constants.defaultExpectationDuration)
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
        XCTAssertThrowsError(try run(stale)) {
            XCTAssertEqual($0 as? EvmGiftSpendError, .refreshRequired)
        }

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
    func startPendingReclaim(
        _ coordinator: EvmGiftSpendCoordinator,
        tracking: MockTransactionTrackingFacadeProtocol,
        key: EvmGiftSpendKey
    ) throws -> () -> Void {
        let pending = EvmTransactionMonitorError.stillPending(transactionHash: trackedHash)
        let error = GiftClaimError.giftClaimFailed(claimingAccountId: recipient, underlyingError: pending)
        let waitStarted = expectation(description: "Late waiter attached")
        var resolve: ((Result<TransactionTrackingResult, Error>) -> Void)?

        stub(tracking) { stub in
            stub.track(any()).thenDoNothing()
            stub.createResultWrapper(for: any(), budget: any()).then { [trackedHash] trackedKey, budget in
                XCTAssertEqual(trackedKey, TransactionTrackingKey(chainId: key.chainId, transactionHash: trackedHash))
                if budget == 1 { return .createWithResult(.stillPending) }

                return CompoundOperationWrapper(targetOperation: AsyncClosureOperation { callback in
                    resolve = callback
                    waitStarted.fulfill()
                })
            }
        }

        let submission = ClosureOperation<Void> { [trackedHash, account] in
            coordinator.didTrack(.init(transactionHash: trackedHash, sender: account, nonce: 1), for: key)
            throw error
        }
        let first = try XCTUnwrap(coordinator.perform(
            .reclaim(recipient), for: key, revision: nil, budget: 1, submission: .init(targetOperation: submission)
        ))
        XCTAssertThrowsError(try run(first))
        wait(for: [waitStarted], timeout: Constants.defaultExpectationDuration)
        let resolveLate = try XCTUnwrap(resolve)
        return {
            let inclusion = TransactionInclusion(blockHash: "0x02", blockNumber: 1, actualFee: 1)
            resolveLate(.success(.resolved(.included(inclusion))))
        }
    }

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
    private(set) var prices: [EvmTransactionPrice] = []
    var submissions: Int { prices.count }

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
        price: EvmTransactionPrice,
        signer _: SigningWrapperProtocol,
        historyDraft _: @escaping EvmHistoryDraftClosure,
        onTracked _: @escaping (EvmSubmittedTransaction) -> Void
    ) -> CompoundOperationWrapper<EvmTransactionMonitorSubmission> {
        prices.append(price)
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
