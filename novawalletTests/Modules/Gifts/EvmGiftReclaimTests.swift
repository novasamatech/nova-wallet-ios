import XCTest
import Cuckoo
import BigInt
import Operation_iOS
import SubstrateSdk
@testable import novawallet

final class EvmGiftReclaimTests: XCTestCase {
    private let queue = OperationQueue()
    private let recipient = Data(repeating: 2, count: 20)
    private let fee = EvmFeeModel(gasLimit: 10, gasPrice: 3)
    private let queryTimeout = 1
    private let connection = ReclaimConnection()
    private let registry = MockChainRegistryProtocol()
    private let contract = Data(repeating: 3, count: 20).toHex(includePrefix: true)
    private lazy var chain = ChainModelGenerator.generateChain(
        assets: [makeAsset(native: true), makeAsset(native: false)], addressPrefix: 0, isEthereumBased: true
    )

    override func setUp() {
        super.setUp()

        stub(registry) { stub in
            stub.getChain(for: any()).thenReturn(chain)
            stub.getConnection(for: any()).thenReturn(connection)
        }
    }

    func testFinalBalanceReconfirmsIncreasesAndDecreasesBeforeSigning() throws {
        let spy = makeSpy()
        let factory = makeFactory(spy: spy)
        let quote = GiftSpendQuote(amount: spy.gift.amount, balance: 400, fee: fee, isNative: true)
        XCTAssertEqual(quote.reclaimAmount, 370)

        for (balance, expected): (BigUInt, BigUInt) in [(1031, 1000), (399, 369), (401, 371)] {
            connection.native = balance
            XCTAssertThrowsError(try run(reclaim(factory, gift: spy.gift, amount: quote.reclaimAmount))) { error in
                guard case let GiftSpendError.amountChanged(updated) = error else {
                    return XCTFail("Expected another confirmation, got \(error)")
                }
                XCTAssertEqual(updated, expected, "balance \(balance)")
            }
        }

        for balance: BigUInt in [0, 30] {
            connection.native = balance
            XCTAssertThrowsError(try run(reclaim(factory, gift: spy.gift, amount: quote.reclaimAmount))) { error in
                guard case GiftSpendError.insufficientFee = error else { return XCTFail("Unexpected error \(error)") }
            }
        }
        XCTAssertEqual(spy.submissions, 0)
        connection.native = 1030
        try run(reclaim(factory, gift: spy.gift, amount: 1000))
        XCTAssertEqual(spy.submissions, 1)
    }

    func testLegacyTokenGiftRequiresNativeGasAtQuoteAndSubmission() throws {
        let spy = makeSpy(native: false)
        let factory = makeFactory(spy: spy)
        connection.token = 370

        let dynamicFee = EvmFeeModel(
            gasLimit: 10,
            eip1559: .init(baseFee: 2, fees: .init(maxFeePerGas: 5, maxPriorityFeePerGas: 1))
        )
        func quote(gas: BigUInt) -> GiftSpendQuote {
            GiftSpendQuote(amount: 1000, balance: 370, fee: dynamicFee, isNative: false, gasBalance: gas)
        }

        XCTAssertEqual(quote(gas: 29).reclaimAmount, 0)
        connection.native = 29
        XCTAssertThrowsError(try run(reclaim(factory, gift: spy.gift, amount: 370, fee: dynamicFee))) { error in
            guard case GiftSpendError.insufficientFee = error else { return XCTFail("Unexpected error \(error)") }
        }
        XCTAssertEqual(spy.submissions, 0)

        XCTAssertEqual(quote(gas: 30).reclaimAmount, 370)
        connection.native = 30
        try run(reclaim(factory, gift: spy.gift, amount: 370, fee: dynamicFee))
        XCTAssertEqual(spy.submissions, 1)
        let price = try XCTUnwrap(spy.prices.first)
        XCTAssertEqual(price.gasLimit, 10)
        guard case let .legacy(gasPrice) = price.pricing else { return XCTFail("Expected legacy reclaim") }
        XCTAssertEqual(gasPrice, 3)
    }

    func testSilentPreflightReleasesReservationAndSaveFailureKeepsInclusion() throws {
        let spy = makeSpy()
        let failedSave = expectation(description: "Failed to write local status")
        let repository = FailingGiftRepository(gift: spy.gift) { failedSave.fulfill() }
        let coordinator = EvmGiftSpendCoordinator(
            tracking: MockTransactionTrackingFacadeProtocol(),
            operationQueue: queue,
            repository: AnyDataProviderRepository(repository)
        )
        let key = EvmGiftSpendKey(spy.gift)
        let factory = makeFactory(spy: spy)

        func reserved() throws -> CompoundOperationWrapper<Void> {
            try XCTUnwrap(coordinator.perform(
                .reclaim(recipient),
                for: key,
                revision: coordinator.revision(for: key),
                budget: 1,
                submission: reclaim(factory, gift: spy.gift, amount: 370)
            ))
        }

        connection.native = nil
        let deadline = TimeInterval(queryTimeout) + Constants.defaultExpectationDuration
        XCTAssertThrowsError(try run(reserved(), timeout: deadline)) { error in
            guard case let GiftClaimError.giftClaimFailed(_, underlying) = error,
                  let rpcError = underlying as? JSONRPCOperationError, case .timeout = rpcError else {
                return XCTFail("Expected a bounded balance request to time out, got \(error)")
            }
        }
        XCTAssertEqual(connection.methods, [EvmBalanceMessage.method])
        XCTAssertEqual(spy.submissions, 0)
        XCTAssertNotNil(coordinator.revision(for: key))
        XCTAssertNoThrow(try coordinator.validateSharing(for: key))

        connection.native = 400
        try run(reserved())
        wait(for: [failedSave], timeout: Constants.defaultExpectationDuration)
        XCTAssertEqual(coordinator.confirmedSpend(for: key), .reclaim(recipient))
        XCTAssertThrowsError(try coordinator.validateSharing(for: key))
        XCTAssertThrowsError(try run(reserved()))
        XCTAssertEqual(spy.submissions, 1)
        XCTAssertEqual(connection.methods.count, 2)
    }

    func testReconfirmationShowsEveryChangedDigit() {
        func display(_ amount: BigUInt, _ locale: String) -> String {
            GiftPrepareShareViewModelFactory.formatReclaimAmount(
                amount, asset: makeAsset(native: true), locale: Locale(identifier: locale)
            )
        }

        XCTAssertEqual(display(1_234_567_000_000_000_000, "en_US"), "1.234567 ETH")
        XCTAssertEqual(display(1_000_000_000_000_000_001, "de_DE"), "1,000000000000000001 ETH")
        XCTAssertEqual(display(1, "de_DE"), "0,000000000000000001 ETH")
        XCTAssertEqual(display(1_000_000_000_000_000_000, "de_DE"), "1 ETH")
    }
}

private extension EvmGiftReclaimTests {
    func makeAsset(native: Bool) -> AssetModel {
        AssetModel(
            assetId: native ? 0 : 1,
            icon: nil,
            name: nil,
            symbol: native ? "ETH" : "TOKEN",
            precision: 18,
            priceId: nil,
            stakings: nil,
            type: native ? AssetType.evmNative.rawValue : AssetType.evmAsset.rawValue,
            typeExtras: native ? nil : .stringValue(contract),
            buyProviders: nil,
            sellProviders: nil,
            source: .remote
        )
    }

    func makeSpy(native: Bool = true) -> FundingSpy {
        let gift = GiftModel(
            amount: 1000,
            chainAssetId: ChainAssetId(chainId: chain.chainId, assetId: native ? 0 : 1),
            status: .pending,
            giftAccountId: Data(repeating: 1, count: 20),
            creationDate: Date(),
            senderMetaId: "owner"
        )
        let result = EvmTransactionMonitorSubmission(status: .success(.init(transactionHash: "0x01", blockHash: "0x02")))
        return FundingSpy(gift: gift, result: .createWithResult(result), balance: nil)
    }

    func makeFactory(spy: FundingSpy) -> EvmGiftClaimFactory {
        let query = EvmGiftBalanceQueryFactory(chainRegistry: registry, timeout: queryTimeout)
        let availability = GiftClaimAvailabilityCheckFactory(
            chainRegistry: registry,
            giftSecretsManager: GiftSecretsManager(keystore: MockKeychain()),
            balanceQueryFactory: spy,
            evmBalanceQueryFactory: query,
            assetInfoFactory: AssetStorageInfoOperationFactory(chainRegistry: registry, operationQueue: queue),
            operationQueue: queue
        )
        return EvmGiftClaimFactory(
            coordinator: EvmGiftSpendCoordinator(
                tracking: MockTransactionTrackingFacadeProtocol(),
                operationQueue: queue,
                repository: AnyDataProviderRepository(InMemoryDataProviderRepository<GiftModel>())
            ),
            balanceQueryFactory: query,
            claimFactory: GiftClaimFactory(
                chainRegistry: registry,
                giftFactory: spy,
                claimAvailabilityCheckFactory: availability,
                operationQueue: queue
            ),
            signingWrapperFactory: DummySigningWrapperFactory(),
            transactionMonitorFactory: spy,
            transferCommandFactory: EvmTransferCommandFactory(),
            operationQueue: queue
        )
    }

    func reclaim(
        _ factory: EvmGiftClaimFactory,
        gift: GiftModel,
        amount: BigUInt,
        fee: EvmFeeModel? = nil
    ) -> CompoundOperationWrapper<Void> {
        factory.createReclaimWrapper(
            gift: gift,
            amount: amount,
            claimingAccountId: recipient,
            evmFee: fee ?? self.fee,
            transferType: gift.chainAssetId.assetId == 0 ? .native : .erc20(contract)
        )
    }

    func run(
        _ wrapper: CompoundOperationWrapper<Void>,
        timeout: TimeInterval = Constants.defaultExpectationDuration
    ) throws {
        let done = expectation(description: "Operation finished")
        wrapper.targetOperation.completionBlock = { done.fulfill() }
        queue.addOperations(wrapper.allOperations, waitUntilFinished: false)
        wait(for: [done], timeout: timeout)
        try wrapper.targetOperation.extractNoCancellableResultData()
    }
}

private final class ReclaimConnection: TestJSONRPCEngine, ChainConnection {
    var native: BigUInt?
    var token: BigUInt?
    var methods: [String] = []
    let urls: [URL] = []
    var state: WebSocketEngine.State { fatalError("Unexpected state request") }

    func changeUrls(_: [URL]) {}
    func connect() {}
    func disconnect(_: Bool) {}

    override func callMethod<P: Encodable, T: Decodable>(
        _ method: String,
        params _: P?,
        options _: JSONRPCOptions,
        completion: ((Result<T, Error>) -> Void)?
    ) throws -> UInt16 {
        methods.append(method)
        let value = method == EvmBalanceMessage.method ? native : token
        if let value, let result = ("0x" + String(value, radix: 16)) as? T {
            DispatchQueue.global().async { completion?(.success(result)) }
        }
        return UInt16(methods.count)
    }
}

final class FailingGiftRepository: DataProviderRepositoryProtocol {
    typealias Model = GiftModel

    let gift: GiftModel
    let onSave: () -> Void

    init(gift: GiftModel, onSave: @escaping () -> Void) {
        self.gift = gift
        self.onSave = onSave
    }

    func fetchOperation(
        by _: @escaping () throws -> String,
        options _: RepositoryFetchOptions
    ) -> BaseOperation<GiftModel?> {
        .createWithResult(gift)
    }

    func saveOperation(
        _ update: @escaping () throws -> [GiftModel],
        _: @escaping () throws -> [String]
    ) -> BaseOperation<Void> {
        let save = ClosureOperation<Void> {
            XCTAssertEqual(try update().map(\.status), [.reclaimed])
            throw InMemoryDataProviderRepositoryError.unsupported
        }
        save.completionBlock = { [onSave] in
            defer { onSave() }
            guard case .failure(InMemoryDataProviderRepositoryError.unsupported) = save.result else {
                return XCTFail("Expected a failed reclaim status write")
            }
        }
        return save
    }

    func fetchAllOperation(with _: RepositoryFetchOptions) -> BaseOperation<[GiftModel]> {
        .createWithResult([gift])
    }

    func fetchOperation(by _: RepositorySliceRequest, options _: RepositoryFetchOptions) -> BaseOperation<[GiftModel]> {
        .createWithResult([gift])
    }

    func replaceOperation(_: @escaping () throws -> [GiftModel]) -> BaseOperation<Void> {
        .createWithError(InMemoryDataProviderRepositoryError.unsupported)
    }

    func fetchCountOperation() -> BaseOperation<Int> { .createWithResult(1) }
    func deleteAllOperation() -> BaseOperation<Void> { .createWithError(InMemoryDataProviderRepositoryError.unsupported) }
}
