import Foundation
import Operation_iOS

final class SwapTokenSelectInteractor {
    weak var presenter: SwapTokenSelectInteractorOutputProtocol?

    let state: SwapTokensFlowStateProtocol
    let side: SwapTokenSelectionSide
    let counterpart: ChainAsset?
    let networksStore: SwapTokenSelectNetworksStoring
    let chainRegistry: ChainRegistryProtocol
    let operationQueue: OperationQueue

    private var assetExchangeService: AssetsExchangeServiceProtocol?
    private let universeCallStore = CancellableCallStore()
    private let swappableCallStore = CancellableCallStore()
    private var hasReportedRoutesFailure = false
    private var hasRetriedVisibility = false

    init(
        state: SwapTokensFlowStateProtocol,
        side: SwapTokenSelectionSide,
        counterpart: ChainAsset?,
        networksStore: SwapTokenSelectNetworksStoring,
        chainRegistry: ChainRegistryProtocol,
        operationQueue: OperationQueue
    ) {
        self.state = state
        self.side = side
        self.counterpart = counterpart
        self.networksStore = networksStore
        self.chainRegistry = chainRegistry
        self.operationQueue = operationQueue
    }

    deinit {
        universeCallStore.cancel()
        swappableCallStore.cancel()
        state.exchangerAvailability.unsubscribe(self)
    }
}

// MARK: Private

private extension SwapTokenSelectInteractor {
    func subscribeAssetList() {
        state.assetListObservable.addObserver(with: self, sendStateOnSubscription: true) { [weak self] _, newState in
            guard let self else { return }

            let assetList = newState.value
            presenter?.didReceive(assetList: assetList)

            if side == .pay, !hasRetriedVisibility, case let .unavailable(retry) = assetList.visibilityPreferences {
                hasRetriedVisibility = true
                retry()
            }
        }
    }

    func subscribeExchangerAvailability() {
        let availability = state.exchangerAvailability

        availability.subscribe(self, notifyingIn: .main) { [weak self] availabilityState in
            guard let self else {
                return
            }

            presenter?.didReceive(
                exchangerRefusal: ExchangerRegionRefusal(state: availabilityState, chainRegistry: chainRegistry)
            )
        }

        availability.refreshCatalogueIfStale()
    }

    func subscribeRoutes() {
        let service = state.setupAssetExchangeService()
        assetExchangeService = service

        service.subscribeUpdates(for: self, notifyingIn: .main) { [weak self] in
            self?.refreshRoutes()
        }
    }

    func fetchRouteUniverse(using service: AssetsExchangeServiceProtocol) {
        let wrapper = switch side {
        case .pay:
            service.fetchAssetsInWrapper(given: nil)
        case .receive:
            service.fetchAssetsOutWrapper(given: nil)
        }

        fetch(wrapper: wrapper, callStore: universeCallStore) { [weak self] chainAssetIds in
            guard let self else {
                return
            }

            let chains = Set(chainAssetIds.map(\.chainId)).reduce(into: [ChainModel.Id: ChainModel]()) {
                $0[$1] = self.chainRegistry.getChain(for: $1)
            }

            presenter?.didReceive(routeUniverse: chainAssetIds, chains: chains)
        }
    }

    func fetchSwappable(with counterpartId: ChainAssetId, using service: AssetsExchangeServiceProtocol) {
        let wrapper = switch side {
        case .pay:
            service.fetchAssetsInWrapper(given: counterpartId)
        case .receive:
            service.fetchAssetsOutWrapper(given: counterpartId)
        }

        fetch(wrapper: wrapper, callStore: swappableCallStore) { [weak self] chainAssetIds in
            self?.presenter?.didReceive(swappable: chainAssetIds)
        }
    }

    func fetch(
        wrapper: CompoundOperationWrapper<Set<ChainAssetId>>,
        callStore: CancellableCallStore,
        completion: @escaping (Set<ChainAssetId>) -> Void
    ) {
        callStore.cancel()

        executeCancellable(
            wrapper: wrapper,
            inOperationQueue: operationQueue,
            backingCallIn: callStore,
            runningCallbackIn: .main
        ) { [weak self] result in
            switch result {
            case let .success(chainAssetIds):
                completion(chainAssetIds)
            case let .failure(error):
                self?.reportRoutesFailure(error)
            }
        }
    }

    func reportRoutesFailure(_ error: Error) {
        guard !hasReportedRoutesFailure else {
            return
        }

        hasReportedRoutesFailure = true
        presenter?.didReceive(error: .routes(error))
    }
}

// MARK: SwapTokenSelectInteractorInputProtocol

extension SwapTokenSelectInteractor: SwapTokenSelectInteractorInputProtocol {
    func setup() {
        presenter?.didReceive(savedNetworks: networksStore.savedNetworks)

        subscribeAssetList()
        subscribeRoutes()
        subscribeExchangerAvailability()
    }

    func refreshRoutes() {
        guard let assetExchangeService else {
            return
        }

        hasReportedRoutesFailure = false

        fetchRouteUniverse(using: assetExchangeService)

        if let counterpartId = counterpart?.chainAssetId {
            fetchSwappable(with: counterpartId, using: assetExchangeService)
        }
    }

    func save(networks: [ChainModel.Id], replacing shownNetworks: Set<ChainModel.Id>) {
        let savedNetworks = SwapTokenSelectNetworksArranger.savedNetworks(
            ticked: networks,
            shown: shownNetworks,
            previouslySaved: networksStore.savedNetworks
        )

        networksStore.save(networks: savedNetworks)
        presenter?.didReceive(savedNetworks: savedNetworks)
    }
}
