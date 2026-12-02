import XCTest
@testable import novawallet
import Foundation_iOS
import Operation_iOS

/// When the history is requested again from its first page, the list keeps what it has until that page comes.
/// Then the operations that only the previous request had brought, its next pages, leave the list.
final class TransactionHistoryPresenterRestartTests: XCTestCase {
    private let chainAsset = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset

    func testOperationsOfPreviousRequestLeaveWithFirstPageOfNewOne() {
        // given
        let setup = makeSetup()
        let items = makeItems(4)

        setup.presenter.didReceive(changes: items.prefix(3).map { .insert(newItem: $0) })

        // when: the storage hands the first operation over again, the new page brings the fourth
        setup.presenter.didReceiveHistoryRestart()

        XCTAssertEqual(setup.shown.shownOperations.last, identifiers(of: items.prefix(3)))

        setup.presenter.didReceive(changes: [.update(newItem: items[0]), .insert(newItem: items[3])])

        XCTAssertEqual(setup.shown.shownOperations.last, identifiers(of: items))

        setup.presenter.didReceiveFirstPageOfRestartedHistory()

        // then
        XCTAssertEqual(setup.shown.shownOperations.last, identifiers(of: [items[0], items[3]]))

        // and what comes later stays
        setup.presenter.didReceive(changes: [.insert(newItem: items[1])])
        setup.presenter.didReceiveFirstPageOfRestartedHistory()

        XCTAssertEqual(setup.shown.shownOperations.last, identifiers(of: [items[0], items[1], items[3]]))
    }

    // an operation that the storage removed while the new request was on its way is no leftover any more
    func testOperationRemovedInTheMeantimeIsNotRemovedAgain() {
        // given
        let setup = makeSetup()
        let items = makeItems(1)

        setup.presenter.didReceive(changes: [.insert(newItem: items[0])])
        setup.presenter.didReceiveHistoryRestart()
        setup.presenter.didReceive(changes: [.delete(deletedIdentifier: items[0].identifier)])

        XCTAssertEqual(setup.shown.shownOperations.last, [])

        // when
        let reloadsBefore = setup.shown.shownOperations.count
        setup.presenter.didReceiveFirstPageOfRestartedHistory()

        // then: nothing is left to remove, so the list is not drawn again
        XCTAssertEqual(setup.shown.shownOperations.count, reloadsBefore)
    }

    func testRequestRepeatedBeforeItsFirstPageKeepsEarlierLeftovers() {
        // given
        let setup = makeSetup()
        let items = makeItems(3)

        setup.presenter.didReceive(changes: [.insert(newItem: items[0])])
        setup.presenter.didReceiveHistoryRestart()
        setup.presenter.didReceive(changes: [.insert(newItem: items[1])])

        // when
        setup.presenter.didReceiveHistoryRestart()
        setup.presenter.didReceive(changes: [.insert(newItem: items[2])])
        setup.presenter.didReceiveFirstPageOfRestartedHistory()

        // then
        XCTAssertEqual(setup.shown.shownOperations.last, [items[2].identifier])
    }

    func testNothingLeavesWithoutRestartOrAfterListWasEmptiedForFilter() {
        // given
        let setup = makeSetup()
        let items = makeItems(2)

        setup.presenter.didReceive(changes: [.insert(newItem: items[0])])
        setup.presenter.didReceiveFirstPageOfRestartedHistory()

        XCTAssertEqual(setup.shown.shownOperations.last, [items[0].identifier])

        // when: the history is requested again and then the user picks a filter
        setup.presenter.didReceiveHistoryRestart()
        setup.presenter.historyFilterDidEdit(filter: .transfers)
        setup.presenter.didReceive(changes: [.insert(newItem: items[1])])
        setup.presenter.didReceiveFirstPageOfRestartedHistory()

        // then
        XCTAssertEqual(setup.shown.shownOperations.last, [items[1].identifier])
        XCTAssertEqual(setup.interactor.filters, [.transfers])
    }
}

private extension TransactionHistoryPresenterRestartTests {
    struct Setup {
        let presenter: TransactionHistoryPresenter
        let interactor: FilterRecordingInteractor
        let shown: ShownOperationsRecordingFactory
        let view: HistoryViewSpy
    }

    /// A presenter that shows every operation it has
    func makeSetup() -> Setup {
        let view = HistoryViewSpy()
        let shown = ShownOperationsRecordingFactory()
        let interactor = FilterRecordingInteractor()

        let presenter = TransactionHistoryPresenter(
            address: "",
            interactor: interactor,
            wireframe: HistoryWireframeDummy(),
            viewModelFactory: shown,
            localizationManager: LocalizationManager.shared,
            logger: Logger.shared
        )

        presenter.view = view
        presenter.didReceive(localFilter: TransactionHistoryAndPredicate(innerFilters: []))

        return Setup(presenter: presenter, interactor: interactor, shown: shown, view: view)
    }

    func makeItems(_ count: Int) -> [TransactionHistoryItem] {
        (0 ..< count).map { _ in
            AssetTransactionGenerator.generateExtrinsic(from: AccountId.random(of: 32)!, chainAsset: chainAsset)
        }
    }

    func identifiers<S: Sequence>(of items: S) -> Set<String> where S.Element == TransactionHistoryItem {
        Set(items.map(\.identifier))
    }
}

private final class FilterRecordingInteractor: TransactionHistoryInteractorInputProtocol {
    private(set) var filters: [WalletHistoryFilter] = []

    func setup() {}

    func set(filter: WalletHistoryFilter) {
        filters.append(filter)
    }

    func retryLocalFilter() {}

    func remakeSubscriptions() {}

    func loadNext() {}
}
