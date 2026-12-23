import XCTest
import Cuckoo
import Operation_iOS
@testable import novawallet

final class TransactionHistoryInteractorTests: XCTestCase {
    func testMigrationInfoIsProvidedForDestinationAsset() throws {
        // given
        let setup = AHMInfoTestSetup()
        let presenter = createPresenter()
        let interactor = try createInteractor(for: setup, assetId: setup.info.destinationData.assetId)
        interactor.presenter = presenter

        let expectation = XCTestExpectation()

        stub(presenter) { stub in
            when(stub.didReceive(ahmFullInfo: any())).then { fullInfo in
                // then
                XCTAssertEqual(fullInfo.info, setup.info)
                expectation.fulfill()
            }
        }

        // when
        interactor.setup()

        wait(for: [expectation], timeout: 10)
    }

    func testMigrationInfoIsNotProvidedForOtherAssetOfDestinationChain() throws {
        // given
        let setup = AHMInfoTestSetup()
        let otherAsset = try XCTUnwrap(
            setup.destinationChain.assets.first { $0.assetId != setup.info.destinationData.assetId }
        )
        let presenter = createPresenter()
        let interactor = try createInteractor(for: setup, assetId: otherAsset.assetId)
        interactor.presenter = presenter

        let expectation = XCTestExpectation()
        expectation.isInverted = true

        stub(presenter) { stub in
            when(stub.didReceive(ahmFullInfo: any())).then { _ in
                expectation.fulfill()
            }
        }

        // when
        interactor.setup()

        // then
        wait(for: [expectation], timeout: 1)
        verify(setup.fetchOperationFactory, times(1)).createWrapper()
    }

    func testMigrationInfoFailureIsNotReportedAsHistoryFailure() throws {
        // given
        let setup = AHMInfoTestSetup()
        let presenter = createPresenter()
        let interactor = try createInteractor(for: setup, assetId: setup.info.destinationData.assetId)
        interactor.presenter = presenter

        stub(setup.fetchOperationFactory) { stub in
            when(stub.createWrapper()).then { .createWithError(CommonError.undefined) }
        }

        let expectation = XCTestExpectation()

        stub(presenter) { stub in
            when(stub.didReceive(error: any())).then { error in
                // then
                guard case .ahmInfoFailed = error else {
                    XCTFail("Unexpected error: \(error)")
                    return
                }

                expectation.fulfill()
            }
        }

        // when
        interactor.setup()

        wait(for: [expectation], timeout: 10)
    }
}

// MARK: - Private

private extension TransactionHistoryInteractorTests {
    func createPresenter() -> MockTransactionHistoryInteractorOutputProtocol {
        let presenter = MockTransactionHistoryInteractorOutputProtocol()

        stub(presenter) { stub in
            when(stub.didReceive(localFilter: any())).thenDoNothing()
            when(stub.didReceiveFetchingState(isComplete: any())).thenDoNothing()
        }

        return presenter
    }

    func createInteractor(
        for setup: AHMInfoTestSetup,
        assetId: AssetModel.Id
    ) throws -> TransactionHistoryInteractor {
        let metaAccount = AccountGenerator.generateMetaAccount()
        let chainAsset = try XCTUnwrap(setup.destinationChain.chainAsset(for: assetId))
        let account = try XCTUnwrap(metaAccount.fetch(for: chainAsset.chain.accountRequest()))

        let fetcherFactory = MockTransactionHistoryFetcherFactoryProtocol()

        stub(fetcherFactory) { stub in
            when(stub.createFetcher(for: any(), chainAsset: any(), pageSize: any(), filter: any())).thenReturn(nil)
        }

        return TransactionHistoryInteractor(
            accountId: account.accountId,
            chainAsset: chainAsset,
            metaAccount: metaAccount,
            fetcherFactory: fetcherFactory,
            chainRegistry: setup.chainRegistry,
            localFilterFactory: TransactionHistoryLocalFilterFactory(providers: [], logger: Logger.shared),
            priceLocalSubscriptionFactory: PriceProviderFactoryStub(),
            currencyManager: CurrencyManagerStub(),
            ahmInfoFactory: AHMFullInfoFactory(
                chainRegistry: setup.chainRegistry,
                ahmInfoRepository: setup.repository
            ),
            operationQueue: setup.operationQueue,
            pageSize: 100
        )
    }
}
