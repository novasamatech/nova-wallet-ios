import NovaAnalytics
import NovaModuleSeam

final class GetTokenOptionsAnalytics: AnalyticsTracking, GetTokenOptionsWireframeProtocolObserver {
    private let destination: ChainAsset

    init(destination: ChainAsset) {
        self.destination = destination
    }

    func observe(_ call: GetTokenOptionsWireframeProtocolCall, phase: ModuleSeamPhase) {
        guard
            phase == .will, case .complete(_, .changeNow) = call,
            let provider = AnalyticsContentValue.providerId(GetTokenOperation.changeNowName),
            let asset = destination.analyticsAssetSymbol,
            let chainId = destination.chain.analyticsChainId else {
            return
        }

        trackAnalytics(.assetFundingDappOpened(provider: provider, asset: asset, chainId: chainId))
    }
}
