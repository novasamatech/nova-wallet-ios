import XCTest
import Cuckoo
import Operation_iOS
import Keystore_iOS
@testable import novawallet

final class ChainAccountCreationServiceTests: XCTestCase {
    private let storageFacade = UserDataStorageTestFacade()
    private let chain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0)

    func testSelectedWalletAccountIsAnnouncedOnceAfterItsOwnerDropsIt() throws {
        let wallet = AccountGenerator.generateMetaAccount()
        let settings = createSettings(selecting: wallet)
        let eventCenter = createEventCenter()

        try createAccountReleasingService(for: wallet.metaId, settings: settings, eventCenter: eventCenter)

        verify(eventCenter, times(1)).notify(with: ParameterMatcher { $0 is ChainAccountChanged })
        verify(eventCenter, times(1)).notify(with: ParameterMatcher { $0 is SelectedWalletSwitched })
    }
}

private extension ChainAccountCreationServiceTests {
    func createSettings(selecting wallet: MetaAccountModel) -> SelectedWalletSettings {
        let settings = SelectedWalletSettings(storageFacade: storageFacade, operationQueue: OperationQueue())
        settings.save(value: wallet)
        settings.setup()

        return settings
    }

    func createEventCenter() -> MockEventCenterProtocol {
        let eventCenter = MockEventCenterProtocol()

        stub(eventCenter) { stub in
            when(stub.notify(with: any())).thenDoNothing()
        }

        return eventCenter
    }

    func createAccountReleasingService(
        for walletId: MetaAccountModel.Id,
        settings: SelectedWalletSettings,
        eventCenter: EventCenterProtocol
    ) throws {
        let operationQueue = OperationQueue()
        operationQueue.isSuspended = true

        let walletRepository = storageFacade.createRepository(mapper: AnyCoreDataMapper(ManagedMetaAccountMapper()))

        var service: ChainAccountCreationService? = ChainAccountCreationService(
            walletCreationRequestFactory: WalletCreationRequestFactory(),
            walletRepository: AnyDataProviderRepository(walletRepository),
            accountOperationFactory: MetaAccountOperationFactory(keystore: InMemoryKeychain()),
            settings: settings,
            eventCenter: eventCenter,
            operationQueue: operationQueue
        )

        let completionExpectation = XCTestExpectation()
        var creationResult: Result<Void, Error>?

        service?.createAccount(for: walletId, chain: chain) { result in
            creationResult = result
            completionExpectation.fulfill()
        }

        service = nil
        operationQueue.isSuspended = false

        wait(for: [completionExpectation], timeout: 10)

        try XCTUnwrap(creationResult).get()
    }
}
