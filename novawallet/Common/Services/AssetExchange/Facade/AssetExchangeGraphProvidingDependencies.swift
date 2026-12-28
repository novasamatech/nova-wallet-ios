import Foundation

struct AssetExchangeGraphProvidingDependencies {
    let feeSupportProvider: AssetsExchangeFeeSupportProviding
    let exchangesStateMediator: AssetsExchangeStateMediating
    let pathCostEstimator: AssetsExchangePathCostEstimating
    let delayedCallExecProvider: WalletDelayedExecutionProviding
    let exchangerProvider: ExchangerAssetsExchangeProvider
}
