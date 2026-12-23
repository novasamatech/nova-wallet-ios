import Foundation

final class ExchangerPathFilter {
    typealias Edge = AnyAssetExchangeEdge

    let inner: AssetExchangePathFilter
    let includesExchanger: Bool
    let swapEdgeChainIds: Set<ChainModel.Id>

    init(
        inner: AssetExchangePathFilter,
        includesExchanger: Bool,
        swapEdgeChainIds: Set<ChainModel.Id>
    ) {
        self.inner = inner
        self.includesExchanger = includesExchanger
        self.swapEdgeChainIds = swapEdgeChainIds
    }
}

private extension ExchangerPathFilter {
    func executesCallWithDelay(on chain: ChainModel) -> Bool {
        inner.delayedCallExecVerifier.executesCallWithDelay(inner.selectedWallet, chain: chain)
    }

    func waitsForSwapEdges(_ edge: Edge, on chain: ChainModel) -> Bool {
        edge.origin.chainId == edge.destination.chainId &&
            chain.hasSwaps &&
            !swapEdgeChainIds.contains(chain.chainId)
    }

    func holdsPalletAssetsDeposit(_ edge: Edge, after predecessor: Edge?, on chain: ChainModel) -> Bool {
        predecessor != nil && AssetType(rawType: chain.asset(for: edge.origin.assetId)?.type) == .statemine
    }

    func shouldVisitExchanger(edge: Edge, predecessor: Edge?) -> Bool {
        guard
            includesExchanger,
            let chain = inner.chainRegistry.getChain(for: edge.origin.chainId),
            !waitsForSwapEdges(edge, on: chain),
            !holdsPalletAssetsDeposit(edge, after: predecessor, on: chain),
            !executesCallWithDelay(on: chain) else {
            return false
        }

        return inner.shouldVisit(edge: edge, predecessor: predecessor)
    }
}

extension ExchangerPathFilter: GraphEdgeFiltering {
    func shouldVisit(edge: Edge, predecessor: Edge?) -> Bool {
        if predecessor?.type == .exchanger {
            return false
        }

        guard edge.type == .exchanger else {
            return inner.shouldVisit(edge: edge, predecessor: predecessor)
        }

        return shouldVisitExchanger(edge: edge, predecessor: predecessor)
    }
}
