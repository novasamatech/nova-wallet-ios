import Cuckoo
import Keystore_iOS
import XCTest
@testable import novawallet

final class SwapTokensFlowStateTests: XCTestCase {
    func testAddingChainAccountUpdatesWalletAndReplacesCachedProvider() {
        let wallet = AccountGenerator.generateMetaAccount()
        let state = SwapTokensFlowState.createForTests(wallet: wallet)
        let previousProvider = state.setupWalletDelayedCallExecProvider()

        let updatedWallet = wallet.replacingChainAccount(AccountGenerator.generateChainAccount())
        state.updateWallet(updatedWallet)
        let updatedProvider = state.setupWalletDelayedCallExecProvider()

        XCTAssertEqual(state.assetExchangeParams.wallet, updatedWallet)
        XCTAssertFalse(previousProvider as AnyObject === updatedProvider as AnyObject)
        XCTAssertTrue(updatedProvider as AnyObject === state.setupWalletDelayedCallExecProvider() as AnyObject)
    }

    func testUpdatingAndRenamingWalletWithSameAccountsReusesProvider() {
        let wallet = AccountGenerator.generateMetaAccount(generatingChainAccounts: 1)
        let state = SwapTokensFlowState.createForTests(wallet: wallet)
        let provider = state.setupWalletDelayedCallExecProvider()

        state.updateWallet(wallet)
        XCTAssertTrue(provider as AnyObject === state.setupWalletDelayedCallExecProvider() as AnyObject)

        state.updateWallet(wallet.replacingName(with: "Renamed"))

        XCTAssertTrue(provider as AnyObject === state.setupWalletDelayedCallExecProvider() as AnyObject)
    }
}

extension SwapTokensFlowState {
    static func createForTests(wallet: MetaAccountModel) -> SwapTokensFlowState {
        let params = AssetExchangeGraphProvidingParams(
            wallet: wallet,
            substrateStorageFacade: SubstrateStorageTestFacade(),
            userDataStorageFacade: UserDataStorageTestFacade(),
            chainRegistry: MockChainRegistryProtocol(),
            operationQueue: OperationQueue(),
            keychain: InMemoryKeychain(),
            settingsManager: InMemorySettingsManager()
        )

        return SwapTokensFlowState(
            assetListObservable: AssetListModelObservable(state: .init(value: AssetListModel())),
            assetExchangeParams: params
        )
    }
}
