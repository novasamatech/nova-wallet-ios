import Foundation

struct ExchangerAdmittedAsset: Equatable {
    let chainAsset: ChainAsset
    let canSend: Bool
    let canReceive: Bool
}

struct ExchangerCatalogueGate {
    let logger: LoggerProtocol?

    init(logger: LoggerProtocol? = nil) {
        self.logger = logger
    }

    func admittedAssets(
        in list: ExchangerAssetList,
        chains: [ChainModel.Id: ChainModel]
    ) -> [ChainAssetId: ExchangerAdmittedAsset] {
        let admitted = list.assets.reduce(into: [ChainAssetId: ExchangerAdmittedAsset]()) { accum, listedAsset in
            let chainAssetId = listedAsset.chainAssetId

            guard
                let chain = chains[chainAssetId.chainId],
                chain.syncMode.enabled(),
                chain.hasSubstrateRuntime || chain.isPureEvm,
                let chainAsset = chain.chainAsset(for: chainAssetId.assetId) else {
                return
            }

            let canSend = listedAsset.canSend && ExchangerDepositCapability.canDeposit(chainAsset)

            guard canSend || listedAsset.canReceive else {
                return
            }

            accum[chainAssetId] = ExchangerAdmittedAsset(
                chainAsset: chainAsset,
                canSend: canSend,
                canReceive: listedAsset.canReceive
            )
        }

        logger?.debug("Exchanger catalogue: \(admitted.count) of \(list.assets.count) assets admitted")

        return admitted
    }

    func admittedPairs(in assets: [ChainAssetId: ExchangerAdmittedAsset]) -> Set<ExchangerPair> {
        let payAssets = assets.values.filter(\.canSend).map(\.chainAsset.chainAssetId)
        let receiveAssets = assets.values.filter(\.canReceive).map(\.chainAsset.chainAssetId)

        return payAssets.reduce(into: Set<ExchangerPair>()) { accum, pay in
            receiveAssets
                .filter { $0 != pay }
                .forEach { accum.insert(ExchangerPair(pay: pay, receive: $0)) }
        }
    }
}

extension ExchangerCatalogueGate {
    func matchesFundingRoutes(
        to destination: ChainAssetId,
        in graph: AssetsExchangeGraphProtocol,
        availability: ExchangerAvailabilityState,
        chainRegistry: ChainRegistryProtocol
    ) -> Bool {
        guard !availability.isRefreshing else { return false }

        let origins = graph.exchangerOrigins(for: destination)
        guard availability.region == .available, let catalogue = availability.catalogue else {
            return origins.isEmpty
        }

        let chains = catalogue.assets.reduce(into: [ChainModel.Id: ChainModel]()) { result, asset in
            let id = asset.chainAssetId.chainId
            if result[id] == nil {
                result[id] = chainRegistry.getChain(for: id)
            }
        }
        let assets = admittedAssets(in: catalogue, chains: chains)
        guard assets[destination]?.canReceive == true else {
            return origins.isEmpty
        }

        let expected = assets.reduce(into: Set<ChainAssetId>()) { result, entry in
            if entry.key != destination, entry.value.canSend {
                result.insert(entry.key)
            }
        }

        return origins == expected
    }
}
