import XCTest
import Cuckoo
import Foundation_iOS
@testable import novawallet

final class TransactionHistoryPresenterTests: XCTestCase {
    func testLoadingFollowsFetchingState() {
        // given
        let view = createView()
        let presenter = createPresenter(for: view)

        // when
        presenter.didReceiveFetchingState(isComplete: false)

        // then
        verify(view, times(1)).startLoading()
        verify(view, never()).stopLoading()

        // when
        presenter.didReceiveFetchingState(isComplete: true)

        // then
        verify(view, times(1)).stopLoading()
    }

    func testHistoryFetchFailureStopsLoading() {
        // given
        let view = createView()
        let presenter = createPresenter(for: view)

        // when
        presenter.didReceive(error: .fetchFailed(CommonError.undefined))

        // then
        verify(view, times(1)).stopLoading()
    }
}

// MARK: - Private

private extension TransactionHistoryPresenterTests {
    func createView() -> MockTransactionHistoryViewProtocol {
        let view = MockTransactionHistoryViewProtocol()

        stub(view) { stub in
            when(stub.startLoading()).thenDoNothing()
            when(stub.stopLoading()).thenDoNothing()
        }

        return view
    }

    func createPresenter(for view: MockTransactionHistoryViewProtocol) -> TransactionHistoryPresenter {
        let presenter = TransactionHistoryPresenter(
            address: "",
            interactor: MockTransactionHistoryInteractorInputProtocol(),
            wireframe: MockTransactionHistoryWireframeProtocol(),
            viewModelFactory: MockTransactionHistoryViewModelFactoryProtocol(),
            localizationManager: LocalizationManager.shared,
            logger: nil
        )

        presenter.view = view

        return presenter
    }
}
