import XCTest
@testable import novawallet
import Operation_iOS

final class TransactionHistoryShownOperationsTests: XCTestCase {
    func testOperationsOfPreviousRequestLeaveWithFirstPageOfNewOne() throws {
        var shown = TransactionHistoryShownOperations()
        let items = try (0 ..< 4).map { _ in try makeItem() }

        shown.apply(changes: items.prefix(3).map { .insert(newItem: $0) })

        // when: the storage hands the first operation over again, the new page brings the fourth
        shown.startNewRequest()
        shown.apply(changes: [.update(newItem: items[0]), .insert(newItem: items[3])])

        // then
        XCTAssertEqual(Set(shown.finishNewRequest()), [items[1].identifier, items[2].identifier])
        XCTAssertEqual(shown.finishNewRequest(), [])
    }

    func testOperationRemovedInTheMeantimeIsNotRemovedAgain() throws {
        var shown = TransactionHistoryShownOperations()
        let items = try (0 ..< 2).map { _ in try makeItem() }

        shown.apply(changes: items.map { .insert(newItem: $0) })

        shown.startNewRequest()
        shown.apply(changes: [.delete(deletedIdentifier: items[0].identifier)])

        XCTAssertEqual(shown.finishNewRequest(), [items[1].identifier])
    }

    func testRequestRepeatedBeforeItsFirstPageKeepsEarlierLeftovers() throws {
        var shown = TransactionHistoryShownOperations()
        let items = try (0 ..< 2).map { _ in try makeItem() }

        shown.apply(changes: [.insert(newItem: items[0])])
        shown.startNewRequest()
        shown.apply(changes: [.insert(newItem: items[1])])
        shown.startNewRequest()

        XCTAssertEqual(Set(shown.finishNewRequest()), Set(items.map(\.identifier)))
    }

    func testNothingLeavesWithoutNewRequestOrAfterListWasEmptied() throws {
        var shown = TransactionHistoryShownOperations()

        shown.apply(changes: [.insert(newItem: try makeItem())])
        XCTAssertEqual(shown.finishNewRequest(), [])

        shown.startNewRequest()
        shown.reset()
        XCTAssertEqual(shown.finishNewRequest(), [])
    }

    private func makeItem() throws -> TransactionHistoryItem {
        try TransactionHistoryItem.makeTransfer(
            from: AccountId.random(of: 32)!,
            chainAsset: ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset
        )
    }
}
