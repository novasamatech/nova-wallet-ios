import XCTest
import Foundation_iOS
import Operation_iOS
import SubstrateSdk
@testable import novawallet

final class EvmGiftLifecycleTests: XCTestCase {
    func testFeeErrorHasOneExitAndCannotRetryClaim() throws {
        let spy = ClaimScreenSpy()
        let presenter = GiftClaimPresenter(
            interactor: spy,
            wireframe: spy,
            viewModelFactory: spy,
            localizationManager: LocalizationManager.shared
        )
        presenter.didInvalidateClaim { XCTFail("Fee error should not offer retry") }
        presenter.didReceive(GiftClaimError.feeExceedsGift)
        presenter.actionClaim()

        let alert = try XCTUnwrap(spy.alert)
        XCTAssertEqual(alert.actions.count, 1)
        XCTAssertNil(alert.closeAction)
        XCTAssertEqual(spy.dismissals, 0)
        let close = try XCTUnwrap(alert.actions.first?.handler)
        close()
        XCTAssertEqual(spy.dismissals, 1)
    }

    func testTeardownCancelsOneRequestPerHolderAndIgnoresLateCallbacksAfterRestart() {
        for count in [1, 10, 20] {
            let engine = DelayedBalanceEngine()
            let serial = DispatchQueue(label: "test.gift.balance")
            let services = (0 ..< count).map { index in
                makeService(holder: UInt8(index), engine: engine, workQueue: serial)
            }
            services.forEach {
                $0.setup()
                $0.setup()
            }
            XCTAssertEqual(engine.callbacks.count, count)
            services.forEach { $0.throttle() }
            XCTAssertEqual(engine.cancelled.count, count)

            let replacements = (0 ..< count).map { index in
                makeService(holder: UInt8(index), engine: engine, workQueue: serial)
            }
            replacements.forEach { $0.setup() }
            XCTAssertEqual(engine.callbacks.count, 2 * count)
            engine.callbacks.prefix(count).forEach { $0() }
            serial.sync {}
            services.forEach { $0.performSyncUp() }
            replacements.forEach { $0.throttle() }
            XCTAssertEqual(engine.cancelled, (1 ... 2 * count).map { UInt16($0) })
            engine.callbacks.suffix(count).forEach { $0() }
            serial.sync {}
            XCTAssertTrue((services + replacements).allSatisfy { !$0.getIsActive() })
            XCTAssertEqual(engine.callbacks.count, 2 * count)
        }
    }

    private func makeService(
        holder: UInt8,
        engine: TestJSONRPCEngine,
        workQueue: DispatchQueue
    ) -> EvmNativeBalanceUpdateService {
        let repository = AnyDataProviderRepository(InMemoryDataProviderRepository<AssetBalance>())
        let queue = OperationQueue()
        return EvmNativeBalanceUpdateService(
            holder: Data(repeating: holder, count: 20).toHex(includePrefix: true),
            chainAssetId: ChainAssetId(chainId: "chain", assetId: 0),
            connection: engine,
            updateHandler: EvmBalanceUpdatePersistentHandler(repository: repository, operationQueue: queue),
            operationQueue: queue,
            workQueue: workQueue,
            block: .init(updateDetectedAt: nil, fetchRequestedAt: .latest),
            logger: Logger.shared
        ) { _ in XCTFail("Cancelled update escaped teardown") }
    }
}

private final class DelayedBalanceEngine: TestJSONRPCEngine {
    var callbacks: [() -> Void] = []
    var cancelled: [UInt16] = []

    override func callMethod<P: Encodable, T: Decodable>(
        _: String,
        params _: P?,
        options _: JSONRPCOptions,
        completion: ((Result<T, Error>) -> Void)?
    ) throws -> UInt16 {
        callbacks.append { completion?(.failure(JSONRPCOperationError.timeout)) }
        return UInt16(callbacks.count)
    }

    override func cancelForIdentifiers(_ identifiers: [UInt16]) {
        cancelled += identifiers
    }
}

private final class ClaimScreenSpy: GiftClaimWireframeProtocol, GiftClaimInteractorInputProtocol,
    GiftClaimViewModelFactoryProtocol {
    var alert: AlertPresentableViewModel?
    var dismissals = 0

    func showClaimFeeError(_ model: AlertPresentableViewModel, from _: ControllerBackedProtocol?) {
        alert = model
    }

    func dismissClaim(from _: ControllerBackedProtocol?) {
        dismissals += 1
    }

    func showManageWallets(from _: ControllerBackedProtocol?) {}
    func complete(from _: ControllerBackedProtocol?, with _: String) {}
    func showError(from _: ControllerBackedProtocol?, title _: String, message _: String, actionTitle _: String) {
        XCTFail("Expected the fee alert")
    }

    func showRetryableError(from _: ControllerBackedProtocol?, locale _: Locale, retryAction _: @escaping () -> Void) {
        XCTFail("Expected no retry")
    }

    func setup() {}
    func changeWallet(to _: MetaAccountModel) {}
    func claimGift(with _: ClaimableGiftDescription) {
        XCTFail("Cannot claim with an invalid quote")
    }

    func createViewModel(
        from _: ClaimableGiftDescription, giftedWallet _: GiftedWalletType, locale _: Locale
    ) -> GiftClaimViewModel? { nil }

    func createGiftUnpackingViewModel(for _: ChainAsset) -> LottieAnimationFrameRange? { nil }
}
