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
    private let routesCallStore = CancellableCallStore()
    private var canReportRouteFailure = false
    private var lastRouteFailure: Error?
    private var reportedRouteFailure: AssetExchangeRouteLoadFailure?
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
        routesCallStore.cancel()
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

        availability.refreshIfNeeded()
    }

    func subscribeRoutes() {
        let service = state.setupAssetExchangeService()
        assetExchangeService = service

        service.subscribeUpdates(for: self, notifyingIn: .main) { [weak self] in
            self?.fetchRoutes()
        }
    }

    func fetchRoutes(given counterpartId: ChainAssetId? = nil) {
        guard let assetExchangeService else { return }

        routesCallStore.cancel()

        let wrapper = switch side {
        case .pay:
            assetExchangeService.fetchAssetsInWrapper(given: counterpartId)
        case .receive:
            assetExchangeService.fetchAssetsOutWrapper(given: counterpartId)
        }

        executeCancellable(
            wrapper: wrapper,
            inOperationQueue: operationQueue,
            backingCallIn: routesCallStore,
            runningCallbackIn: .main
        ) { [weak self] result in
            guard let self else { return }

            switch result {
            case let .success(chainAssetIds):
                if counterpartId != nil {
                    presenter?.didReceive(swappable: chainAssetIds)
                } else {
                    provideRouteUniverse(chainAssetIds)
                }
            case let .failure(error):
                if let failure = error as? AssetExchangeRouteLoadFailure {
                    if failure === reportedRouteFailure, lastRouteFailure == nil { return }
                    presenter?.didReceive(routeUniverse: nil, chains: [:])
                }

                lastRouteFailure = error
                if canReportRouteFailure {
                    deliverRouteFailure(error)
                }
            }
        }
    }

    func provideRouteUniverse(_ chainAssetIds: Set<ChainAssetId>) {
        let chains = Set(chainAssetIds.map(\.chainId)).reduce(into: [ChainModel.Id: ChainModel]()) {
            $0[$1] = self.chainRegistry.getChain(for: $1)
        }

        if !chainAssetIds.isEmpty {
            reportedRouteFailure = nil
        }

        if reportedRouteFailure == nil || !canReportRouteFailure {
            lastRouteFailure = nil
        }

        presenter?.didReceive(routeUniverse: chainAssetIds, chains: chains)

        guard let counterpartId = counterpart?.chainAssetId else { return }

        if chainAssetIds.isEmpty {
            presenter?.didReceive(swappable: [])
        } else {
            fetchRoutes(given: counterpartId)
        }
    }

    func deliverRouteFailure(_ error: Error) {
        let failure = error as? AssetExchangeRouteLoadFailure
        guard failure == nil || failure !== reportedRouteFailure else { return }

        canReportRouteFailure = presenter?.didReceive(error: .routes(failure?.cause ?? error)) == true
        if canReportRouteFailure {
            reportedRouteFailure = failure
        }
    }
}

// MARK: SwapTokenSelectInteractorInputProtocol

extension SwapTokenSelectInteractor: SwapTokenSelectInteractorInputProtocol {
    func setup() {
        presenter?.didReceive(savedNetworks: networksStore.savedNetworks)

        subscribeAssetList()
        subscribeExchangerAvailability()
        subscribeRoutes()
    }

    func enableRouteFailureReporting() {
        guard !canReportRouteFailure else { return }

        canReportRouteFailure = true
        if let lastRouteFailure, !routesCallStore.hasCall {
            deliverRouteFailure(lastRouteFailure)
        }
    }

    func refreshRoutes() {
        guard let failure = lastRouteFailure else { return }

        lastRouteFailure = nil
        if let failure = failure as? AssetExchangeRouteLoadFailure {
            reportedRouteFailure = failure
            assetExchangeService?.retryFailedExchanges()
        } else {
            fetchRoutes()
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
