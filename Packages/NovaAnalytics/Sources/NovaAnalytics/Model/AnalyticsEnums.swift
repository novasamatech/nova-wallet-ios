import Foundation

public enum AssetCategory: String, CaseIterable, AnalyticsPropertyConvertible {
    case nativeToken = "native_token"
    case stablecoin
    case wrappedToken = "wrapped_token"
    case other
}

public enum WalletCreationMethod: String, CaseIterable, AnalyticsPropertyConvertible {
    case create
    case importMnemonic = "import_mnemonic"
    case importSeed = "import_seed"
    case importJson = "import_json"
    case importLedger = "import_ledger"
    case importParitySigner = "import_parity_signer"
    case importPolkadotVault = "import_polkadot_vault"
    case importWatchOnly = "import_watch_only"
    case cloudBackup = "cloud_backup"
}

public enum SwapSource: String, CaseIterable, AnalyticsPropertyConvertible {
    case assetDetails = "asset_details"
    case getToken = "get_token"
    case mainScreen = "main_screen"
    case operationDetails = "operation_details"
    case retry
    case swapsTab = "swaps_tab"
}

public enum SwapNetworkFilterSource: String, CaseIterable, AnalyticsPropertyConvertible {
    case chip
    case networksSheet = "networks_sheet"
}

public enum SwapNetworkFilterMode: String, CaseIterable, AnalyticsPropertyConvertible {
    case all
    case filtered
}

public enum SwapTokenPickerSide: String, CaseIterable, AnalyticsPropertyConvertible {
    case pay
    case receive
}

public enum SwapLoadFailureReason: String, CaseIterable, AnalyticsPropertyConvertible {
    case networkError = "network_error"
    case unknown
}

public enum SwapFailureReason: String, CaseIterable, AnalyticsPropertyConvertible {
    case networkError = "network_error"
    case executionReverted = "execution_reverted"
    case userCancelled = "user_cancelled"
    case unknown
}

public enum SwapRouteKind: String, CaseIterable, AnalyticsPropertyConvertible {
    case onChain = "on_chain"
    case exchanger
    case mixed
}

public enum SwapExchangerOrderStatus: String, CaseIterable, AnalyticsPropertyConvertible {
    case completed
    case refunded
    case failed
    case expired
}

public enum StakingStage: String, CaseIterable, AnalyticsPropertyConvertible {
    case landing
    case setup
    case typeSelection = "type_selection"
    case confirm
    case whereToStake = "where_to_stake"
    case subnetSelect = "subnet_select"
    case subnetDetails = "subnet_details"
    case validatorSelect = "validator_select"
}

public enum SwapStage: String, CaseIterable, AnalyticsPropertyConvertible {
    case setup
    case confirm
}

public enum FeatureId: String, CaseIterable, AnalyticsPropertyConvertible {
    case staking
    case governance
    case crowdloans
    case dapps
    case nft
    case swap
    case buy
    case send
    case receive
    case settings
}

public enum OnboardingSource: String, CaseIterable, AnalyticsPropertyConvertible {
    case freshInstall = "fresh_install"
    case addWallet = "add_wallet"
}

public enum WalletCreationStep: String, CaseIterable, AnalyticsPropertyConvertible {
    case welcome
    case backup
    case confirmMnemonic = "confirm_mnemonic"
    case pinSetup = "pin_setup"
    case seedEntry = "seed_entry"
    case jsonUpload = "json_upload"
    case ledgerConnect = "ledger_connect"
    case other
}

public enum SignSource: String, CaseIterable, AnalyticsPropertyConvertible {
    case dappBrowser = "dapp_browser"
    case walletConnect = "walletconnect"
}

public enum AnalyticsTab: String, CaseIterable, AnalyticsPropertyConvertible {
    case assets
    case vote
    case dapps
    case swaps
    case staking
    case settings
}

public enum AnalyticsAssetListStyle: String, CaseIterable, AnalyticsPropertyConvertible {
    case tokens
    case networks
}

public enum StakingAnalyticsType: String, CaseIterable, AnalyticsPropertyConvertible {
    case direct
    case pool
    case mythos
    case subtensor
    case unsupported
}

public enum TransactionFailureReason: String, CaseIterable, AnalyticsPropertyConvertible {
    case userCancelled = "user_cancelled"
    case networkError = "network_error"
    case unknown
    case slippageExceeded = "slippage_exceeded"
    case rootStakeLocked = "root_stake_locked"
    case notSubmitted = "not_submitted"
    case chainCondition = "chain_condition"
    case dispatchOther = "dispatch_other"
    case tooHeavy = "too_heavy"
    case fundUnavailable = "fund_unavailable"
    case belowMinimum = "below_minimum"
}

public enum SignFailureReason: String, CaseIterable, AnalyticsPropertyConvertible {
    case signingFailed = "signing_failed"
    case noSession = "no_session"
    case unsupportedRequest = "unsupported_request"
}

public enum DAppOpenSource: String, CaseIterable, AnalyticsPropertyConvertible {
    case catalog
    case favorites
    case search
    case manualUrl = "manual_url"
}

public enum DAppStakingPromptPlacement: String, CaseIterable, AnalyticsPropertyConvertible {
    case searchBanner = "search_banner"
    case notice
}

public enum DAppStakingPromptKind: String, CaseIterable, AnalyticsPropertyConvertible {
    case bittensor
    case staking
}

public enum DAppStakingPromptAction: String, CaseIterable, AnalyticsPropertyConvertible {
    case goToStaking = "go_to_staking"
    case continueToSite = "continue_to_site"
}

public enum VoteDirection: String, CaseIterable, AnalyticsPropertyConvertible {
    case aye
    case nay
    case abstain
}

public enum ConvictionLevel: String, CaseIterable, AnalyticsPropertyConvertible {
    case noLockup = "0.1x"
    case locked1x = "1x"
    case locked2x = "2x"
    case locked3x = "3x"
    case locked4x = "4x"
    case locked5x = "5x"
    case locked6x = "6x"
}

public enum StakingFlowSource: String, CaseIterable, AnalyticsPropertyConvertible {
    case dashboard
    case assetDetails = "asset_details"
    case deepLink = "deep_link"
    case portfolioAddPosition = "portfolio_add_position"
    case resultDiscover = "result_discover"
    case dappSearchBanner = "dapp_search_banner"
    case dappNotice = "dapp_notice"
}

public enum AnalyticsBannerScreen: String, CaseIterable, AnalyticsPropertyConvertible {
    case dApps = "dapps"
    case assets
    case ahmKusama = "ahm_kusama"
    case ahmPolkadot = "ahm_polkadot"
    case unknown
}
