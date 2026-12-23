import Foundation
import Foundation_iOS

final class SwapTokenSelectPresenter {
    weak var view: SwapTokenSelectViewProtocol?
    let wireframe: SwapTokenSelectWireframeProtocol
    let interactor: SwapTokenSelectInteractorInputProtocol
    let viewModelFactory: SwapTokenSelectViewModelFactoryProtocol
    let side: SwapTokenSelectionSide
    let context: SwapTokenSelectionContext
    let wallet: MetaAccountModel
    let completion: (SwapTokenSelectionResult) -> Void
    let accountAddedCompletion: (SwapTokenSelectionResult) -> Void
    let logger: LoggerProtocol
    let chainAccountCreationService = ChainAccountCreationService.createDefault()

    private var assetList: AssetListModel?
    private(set) var routeUniverse: Set<ChainAssetId>?
    private var routeChains: [ChainModel.Id: ChainModel] = [:]
    private(set) var swappable: Set<ChainAssetId>?
    private var knownIncompatible: Set<ChainAssetId>?
    private var exchangerRefusal: ExchangerRegionRefusal?
    private var savedNetworks: [ChainModel.Id] = []
    private(set) var selectedNetworks: Set<ChainModel.Id> = []
    private var query: String = ""
    private var list: SwapTokenSelectList?
    private var pendingChainAssetId: ChainAssetId?
    private var isFinished = false
    private(set) var isRoutesRetryShown = false
    private var hasRoutesFailure = false
    private var balancesLoadingTimedOut = false
    private lazy var balancesLoadingScheduler = Scheduler(with: self, callbackQueue: .main)

    init(
        interactor: SwapTokenSelectInteractorInputProtocol,
        wireframe: SwapTokenSelectWireframeProtocol,
        viewModelFactory: SwapTokenSelectViewModelFactoryProtocol,
        side: SwapTokenSelectionSide,
        context: SwapTokenSelectionContext,
        wallet: MetaAccountModel,
        completion: @escaping (SwapTokenSelectionResult) -> Void,
        accountAddedCompletion: @escaping (SwapTokenSelectionResult) -> Void,
        localizationManager: LocalizationManagerProtocol,
        logger: LoggerProtocol
    ) {
        self.interactor = interactor
        self.wireframe = wireframe
        self.viewModelFactory = viewModelFactory
        self.side = side
        self.context = context
        self.wallet = wallet
        self.completion = completion
        self.accountAddedCompletion = accountAddedCompletion
        self.logger = logger
        self.localizationManager = localizationManager
    }
}

// MARK: Private

private extension SwapTokenSelectPresenter {
    func provideTitle() {
        let strings = R.string(preferredLanguages: selectedLocale.rLanguages).localizable

        let title = side == .pay
            ? strings.swapsSetupAssetActionSelectPay()
            : strings.swapsSetupAssetActionSelectReceive()

        view?.didReceive(title: title)
    }

    func rebuildList() {
        let displayedSwappable = swappable ?? knownIncompatible.flatMap { routeUniverse?.subtracting($0) }

        list = assetList.flatMap { assetList in
            SwapTokenSelectListBuilder.build(
                from: SwapTokenSelectListParams(
                    side: side,
                    context: context,
                    assetList: assetList,
                    wallet: wallet,
                    routeUniverse: hasRoutesFailure ? [] : routeUniverse,
                    routeChains: routeChains,
                    swappable: hasRoutesFailure ? [] : displayedSwappable,
                    query: query,
                    networkFilter: selectedNetworks,
                    showsPendingBalances: !balancesLoadingTimedOut,
                    exchangerRefusal: exchangerRefusal
                )
            )
        }

        scheduleBalancesLoadingTimeoutIfNeeded()
        provideList()
        provideChips()
    }

    func scheduleBalancesLoadingTimeoutIfNeeded() {
        guard list?.balancesLoading == true, !balancesLoadingScheduler.isScheduled else { return }

        balancesLoadingScheduler.notifyAfter(Constants.balancesLoadingTimeout)
    }

    func provideList() {
        let params = SwapTokenSelectListViewModelParams(
            currentChainAssetId: context.current?.chainAssetId,
            pendingChainAssetId: pendingChainAssetId,
            counterpartSymbol: context.counterpart?.asset.symbol,
            isSearching: !query.isEmpty,
            isFiltering: !selectedNetworks.isEmpty,
            hasRoutesFailure: hasRoutesFailure
        )

        let viewModel = viewModelFactory.createListViewModel(from: list, params: params, locale: selectedLocale)
        view?.didReceive(list: viewModel)
    }

    func provideChips() {
        let chipRow = SwapTokenSelectNetworksArranger.chipRow(
            from: list?.networks ?? [],
            savedNetworks: savedNetworks
        )

        let viewModels = viewModelFactory.createChipViewModels(
            from: chipRow,
            selectedNetworks: selectedNetworks,
            locale: selectedLocale
        )

        view?.didReceive(chips: viewModels)
    }

    func showNetworkSelection() {
        guard !isFinished, let networks = list?.networks else { return }

        clearPendingSelection()

        let viewModels = viewModelFactory.createNetworkViewModels(
            from: SwapTokenSelectNetworksArranger.sheetOrder(of: networks),
            selectedNetworks: SwapTokenSelectNetworksArranger.sheetSelection(
                savedNetworks: savedNetworks,
                selectedNetworks: selectedNetworks
            )
        )

        let shownNetworks = Set(networks.map(\.chainId))

        wireframe.showNetworkSelection(from: view, viewModels: viewModels) { [weak self] chainIds in
            self?.selectedNetworks = Set(chainIds)
            self?.interactor.save(networks: chainIds, replacing: shownNetworks)
            self?.view?.didCompleteNetworkSelection()
        }
    }

    func findChainAsset(for chainAssetId: ChainAssetId) -> ChainAsset? {
        guard let list else { return nil }

        let items = list.yourTokens + list.otherTokens + list.notAvailable + list.notSwappable

        return items.first { $0.chainAsset.chainAssetId == chainAssetId }?.chainAsset
    }

    func completeSelectionIfPossible(of chainAsset: ChainAsset) {
        guard context.counterpart != nil else {
            complete(with: .selected(chainAsset))
            return
        }

        guard let swappable else {
            pendingChainAssetId = chainAsset.chainAssetId
            provideList()
            interactor.refreshRoutes()
            return
        }

        if swappable.contains(chainAsset.chainAssetId) {
            complete(with: .selected(chainAsset))
        } else {
            complete(with: .selectedClearingCounterpart(chainAsset))
        }
    }

    func complete(with result: SwapTokenSelectionResult, afterAddingAccount: Bool = false) {
        guard !isFinished else { return }

        finish()
        (afterAddingAccount ? accountAddedCompletion : completion)(result)
    }

    func finish() {
        isFinished = true
        pendingChainAssetId = nil
        wireframe.close(view: view)
    }

    func isNotAvailable(_ chainAssetId: ChainAssetId) -> Bool {
        list?.notAvailable.contains { $0.chainAsset.chainAssetId == chainAssetId } ?? false
    }

    func showNotAvailableExplanation(for chainAsset: ChainAsset) {
        let viewModel = viewModelFactory.createNotAvailableViewModel(for: chainAsset)
        wireframe.showNotAvailable(from: view, viewModel: viewModel)
    }
}

// MARK: Account added

extension SwapTokenSelectPresenter {
    func didAddAccount(for chainAsset: ChainAsset) {
        complete(with: .selected(chainAsset), afterAddingAccount: true)
    }
}

// MARK: SwapTokenSelectPresenterProtocol

extension SwapTokenSelectPresenter: SwapTokenSelectPresenterProtocol {
    func setup() {
        provideTitle()
        provideList()
        provideChips()

        interactor.setup()
    }

    func didBecomeFrontmost() {
        interactor.enableRouteFailureReporting()
    }

    func search(query: String) {
        self.query = query
        rebuildList()
    }

    func selectChip(_ kind: SwapTokenSelectChipViewModel.Kind) {
        switch kind {
        case .all:
            selectedNetworks = []
        case let .network(chainId):
            if selectedNetworks.contains(chainId) {
                selectedNetworks.remove(chainId)
            } else {
                selectedNetworks.insert(chainId)
            }
        case .more:
            showNetworkSelection()
            return
        }

        rebuildList()
    }

    func selectToken(with chainAssetId: ChainAssetId) {
        clearPendingSelection()

        guard !isFinished, let chainAsset = findChainAsset(for: chainAssetId) else { return }

        if isNotAvailable(chainAssetId) {
            showNotAvailableExplanation(for: chainAsset)
        } else if chainAssetId == context.current?.chainAssetId {
            finish()
        } else if !hasAccount(on: chainAsset.chain) {
            startAddingAccount(for: chainAsset)
        } else {
            completeSelectionIfPossible(of: chainAsset)
        }
    }

    func clearPendingSelection() {
        if pendingChainAssetId != nil {
            pendingChainAssetId = nil
            provideList()
        }
    }

    func retryRoutes() {
        guard !isFinished, isRoutesRetryShown || routeUniverse?.isEmpty != true else { return }

        isRoutesRetryShown = false
        if hasRoutesFailure {
            hasRoutesFailure = false
            rebuildList()
        }

        interactor.refreshRoutes()
    }

    func close() {
        guard !isFinished else { return }

        finish()
    }
}

// MARK: SwapTokenSelectInteractorOutputProtocol

extension SwapTokenSelectPresenter: SwapTokenSelectInteractorOutputProtocol {
    func didReceive(assetList: AssetListModel) {
        self.assetList = assetList
        rebuildList()
    }

    func didReceive(routeUniverse: Set<ChainAssetId>?, chains: [ChainModel.Id: ChainModel]) {
        hasRoutesFailure = routeUniverse == nil
        self.routeUniverse = routeUniverse
        routeChains = chains
        swappable = nil
        knownIncompatible = routeUniverse.flatMap { knownIncompatible?.intersection($0) }

        if isRoutesRetryShown, routeUniverse?.isEmpty == false {
            isRoutesRetryShown = false
            wireframe.dismissRoutesRetry { [weak self] in
                self?.interactor.enableRouteFailureReporting()
            }
        }

        if let pendingChainAssetId, routeUniverse?.contains(pendingChainAssetId) != true {
            self.pendingChainAssetId = nil
        }

        rebuildList()
    }

    func didReceive(swappable: Set<ChainAssetId>) {
        let pendingId = pendingChainAssetId
        pendingChainAssetId = nil
        self.swappable = swappable
        knownIncompatible = routeUniverse.flatMap { $0.isEmpty ? nil : $0.subtracting(swappable) }
        rebuildList()

        if let pendingId, view?.isFrontmost == true {
            selectToken(with: pendingId)
        }
    }

    func didReceive(exchangerRefusal: ExchangerRegionRefusal?) {
        guard self.exchangerRefusal != exchangerRefusal else { return }

        self.exchangerRefusal = exchangerRefusal
        rebuildList()
    }

    func didReceive(savedNetworks: [ChainModel.Id]) {
        self.savedNetworks = savedNetworks
        rebuildList()
    }

    func didReceive(error: SwapTokenSelectError) -> Bool {
        guard !isFinished, !isRoutesRetryShown else { return true }

        logger.error("Token select error: \(error)")
        clearPendingSelection()

        isRoutesRetryShown = wireframe.presentRoutesRetry(
            on: view,
            locale: selectedLocale,
            retryAction: { [weak self] in
                guard let self, isRoutesRetryShown else { return }
                retryRoutes()
            },
            skipAction: { [weak self] in
                self?.isRoutesRetryShown = false
            }
        )

        if !isRoutesRetryShown { view?.notifyWhenFrontmost() }
        return isRoutesRetryShown
    }
}

// MARK: SchedulerDelegate

extension SwapTokenSelectPresenter: SchedulerDelegate {
    func didTrigger(scheduler _: SchedulerProtocol) {
        balancesLoadingTimedOut = true
        rebuildList()
    }
}

// MARK: Localizable

extension SwapTokenSelectPresenter: Localizable {
    func applyLocalization() {
        guard view?.isSetup == true else { return }

        provideTitle()
        provideList()
        provideChips()
    }
}

// MARK: Constants

private extension SwapTokenSelectPresenter {
    enum Constants {
        static let balancesLoadingTimeout: TimeInterval = 3
    }
}
