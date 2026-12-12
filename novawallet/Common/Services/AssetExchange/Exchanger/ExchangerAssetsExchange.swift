import Foundation
import Operation_iOS

final class ExchangerAssetsExchange {
    let edges: [ExchangerExchangeEdge]

    init(edges: [ExchangerExchangeEdge]) {
        self.edges = edges
    }
}

extension ExchangerAssetsExchange: AssetsExchangeProtocol {
    func availableDirectSwapConnections() -> CompoundOperationWrapper<[any AssetExchangableGraphEdge]> {
        .createWithResult(edges)
    }
}
