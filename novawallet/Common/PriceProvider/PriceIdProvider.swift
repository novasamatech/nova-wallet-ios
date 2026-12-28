import Foundation
import Combine

protocol PriceIdProviderProtocol {
    var priceIdsObservable: Observable<Set<AssetModel.PriceId>> { get }
}

class PriceIdProvider: PriceIdProviderProtocol {
    let chainRegistry: ChainRegistryProtocol
    let queue: DispatchQueue

    let priceIdsObservable: Observable<Set<AssetModel.PriceId>> = .init(state: Set())

    init(
        chainRegistry: ChainRegistryProtocol,
        queue: DispatchQueue = DispatchQueue(label: "io.novasama.priceids", qos: .utility)
    ) {
        self.chainRegistry = chainRegistry
        self.queue = queue
        subscribe()
    }

    func subscribe() {
        chainRegistry.chainsSubscribe(
            self,
            runningInQueue: queue
        ) { [weak self, chainRegistry] changes in
            guard !changes.isEmpty else {
                return
            }
            let allChains = chainRegistry.availableChainIds?.compactMap {
                chainRegistry.getChain(for: $0)
            } ?? []

            let priceIds = Set(allChains.flatMap { $0.assets.compactMap(\.priceId) })

            DispatchQueue.main.async { [weak self] in
                self?.priceIdsObservable.state = priceIds
            }
        }
    }

    deinit {
        chainRegistry.chainsUnsubscribe(self)
    }
}
