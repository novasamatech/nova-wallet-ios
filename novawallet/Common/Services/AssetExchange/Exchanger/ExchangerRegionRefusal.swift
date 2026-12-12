import Foundation

struct ExchangerRegionRefusal: Equatable {
    let assets: [ChainAssetId: ExchangerAdmittedAsset]

    init?(
        state: ExchangerAvailabilityState,
        chains: [ChainModel.Id: ChainModel],
        gate: ExchangerCatalogueGate = ExchangerCatalogueGate()
    ) {
        guard state.region == .refused, let catalogue = state.catalogue else {
            return nil
        }

        assets = gate.admittedAssets(in: catalogue, chains: chains)
    }

    init?(state: ExchangerAvailabilityState, chainRegistry: ChainRegistryProtocol) {
        let chainIds = Set(state.catalogue?.assets.map(\.chainAssetId.chainId) ?? [])

        let chains = chainIds.reduce(into: [ChainModel.Id: ChainModel]()) { accum, chainId in
            accum[chainId] = chainRegistry.getChain(for: chainId)
        }

        self.init(state: state, chains: chains)
    }

    func refuses(pay: ChainAssetId, receive: ChainAssetId) -> Bool {
        pay != receive && assets[pay]?.canSend == true && assets[receive]?.canReceive == true
    }
}
