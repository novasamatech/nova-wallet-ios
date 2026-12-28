import Operation_iOS
import SubstrateSdk
import UIKit

final class SubtensorStakeSetupInteractor: SubtensorBaseInteractor {
    var presenter: SubtensorStakeSetupInteractorOutputProtocol? {
        get {
            basePresenter as? SubtensorStakeSetupInteractorOutputProtocol
        }

        set {
            basePresenter = newValue
        }
    }

    let presetOperationFactory: SubtensorValidatorPresetOperationFactoryProtocol
    let yieldOperationFactory: SubtensorYieldOperationFactoryProtocol
    let recommendationOperationFactory: SubtensorRecommendationOperationFactoryProtocol
    let maxApyOperationFactory: SubtensorMaxApyOperationFactoryProtocol
    let subnetsOperationFactory: SubtensorSubnetsOperationFactoryProtocol
    let earnSettings: SubtensorEarnSettingsProtocol
    let blockTimeOperationFactory: BlockTimeOperationFactoryProtocol
    let directoryOperationFactory: SubtensorValidatorDirectoryOperationFactoryProtocol

    private let makeSwapState: () -> SwapTokensFlowStateProtocol?
    private var swapState: SwapTokensFlowStateProtocol?
    private var availability: ExchangerAvailabilityState?
    private var swapService: AssetsExchangeServiceProtocol?
    private let routeCallStore = CancellableCallStore()
    private let quickPickCallStore = CancellableCallStore()
    private let validatorCallStore = CancellableCallStore()
    private let yieldsCallStore = CancellableCallStore()
    private let rankingCallStore = CancellableCallStore()
    private let subnetCallStore = CancellableCallStore()
    private let heldValidatorsCallStore = CancellableCallStore()

    init(
        flowServices: SubtensorFlowServices,
        state: SubtensorSharedStateProtocol,
        makeSwapState: @escaping () -> SwapTokensFlowStateProtocol?,
        blockTimeOperationFactory: BlockTimeOperationFactoryProtocol,
        logger: LoggerProtocol
    ) {
        self.makeSwapState = makeSwapState
        presetOperationFactory = state.earnServices.validatorPresetOperationFactory
        yieldOperationFactory = state.earnServices.yieldOperationFactory
        recommendationOperationFactory = state.earnServices.recommendationOperationFactory
        maxApyOperationFactory = state.earnServices.maxApyOperationFactory
        subnetsOperationFactory = state.subnetsOperationFactory
        earnSettings = state.earnServices.earnSettings
        directoryOperationFactory = state.earnServices.validatorDirectoryOperationFactory
        self.blockTimeOperationFactory = blockTimeOperationFactory

        super.init(flowServices: flowServices, state: state, logger: logger)
    }

    deinit {
        routeCallStore.cancel()
        quickPickCallStore.cancel()
        validatorCallStore.cancel()
        yieldsCallStore.cancel()
        rankingCallStore.cancel()
        subnetCallStore.cancel()
        heldValidatorsCallStore.cancel()
    }
}

private extension SubtensorStakeSetupInteractor {
    func fetchTaoRoutes() {
        routeCallStore.cancel()

        guard let swapState, let availability, !availability.isRefreshing else { return }

        executeCancellable(
            wrapper: swapState.fundingRouteWrapper(to: chainAsset.chainAssetId, availability: availability),
            inOperationQueue: operationQueue,
            backingCallIn: routeCallStore,
            runningCallbackIn: .main
        ) { [weak self] result in
            guard let self else { return }

            switch result {
            case .success(nil):
                presenter?.didReceiveTaoFunding(nil)
            case let .success(.some(hasRoute)):
                if hasRoute {
                    presenter?.didReceiveTaoFunding(.swap(swapState))
                } else if TokenOperation.checkReceiveOperationAvailable(
                    walletType: selectedAccount.type,
                    chainAsset: chainAsset
                ).available {
                    presenter?.didReceiveTaoFunding(.receive)
                } else {
                    presenter?.didReceiveTaoFunding(nil)
                }
            case let .failure(error):
                logger.error("TAO routes unavailable: \(error)")
            }
        }
    }

    func loadRemoteRankingView(keepingExpiredSeed: Bool) {
        let recommendationOperationFactory = recommendationOperationFactory
        let rankingWrapper = recommendationOperationFactory.createRankedSubnetsWrapper()

        let resolveOperation = ClosureOperation<SubtensorRankedSubnets?> {
            do {
                return try rankingWrapper.targetOperation.extractNoCancellableResultData()
            } catch BittensorApiError.generationStale {
                return recommendationOperationFactory.cachedRankedSubnets().value
            }
        }

        resolveOperation.addDependency(rankingWrapper.targetOperation)

        executeCancellable(
            wrapper: rankingWrapper.insertingTail(operation: resolveOperation),
            inOperationQueue: operationQueue,
            backingCallIn: rankingCallStore,
            runningCallbackIn: .main
        ) { [weak self] result in
            switch result {
            case let .success(rankingView):
                if rankingView != nil || !keepingExpiredSeed {
                    self?.presenter?.didReceiveRankingView(rankingView)
                }
            case let .failure(error):
                self?.logger.warning("Subtensor ranking view unavailable for the setup: \(error)")

                if !keepingExpiredSeed {
                    self?.presenter?.didReceiveRankingView(nil)
                }
            }
        }
    }

    func provideValidator(
        using wrapper: CompoundOperationWrapper<SubtensorValidatorDirectoryItem?>,
        subnet: SubtensorSubnetRef
    ) {
        validatorCallStore.cancel()

        executeCancellable(
            wrapper: wrapper,
            inOperationQueue: operationQueue,
            backingCallIn: validatorCallStore,
            runningCallbackIn: .main
        ) { [weak self] result in
            switch result {
            case let .success(validator):
                self?.presenter?.didReceiveValidator(validator, on: subnet)
            case let .failure(error):
                self?.logger.error("Subtensor validator preset failed: \(error)")
                self?.presenter?.didFailValidator(error, on: subnet)
            }
        }
    }
}

extension SubtensorStakeSetupInteractor: SubtensorStakeSetupInteractorInputProtocol {
    func observeTaoFunding() {
        guard swapState == nil, let state = makeSwapState() else {
            return
        }

        swapState = state
        state.subscribeAssetExchangeService(for: self) { [weak self] service in
            guard let self else { return }

            routeCallStore.cancel()
            swapService?.unsubscribeUpdates(for: self)
            swapService = service
            service.subscribeUpdates(for: self, notifyingIn: .main) { [weak self] in
                self?.fetchTaoRoutes()
            }
        }

        state.exchangerAvailability.refresh()
        state.exchangerAvailability.subscribe(self, notifyingIn: .main) { [weak self] availability in
            guard let self else { return }

            self.availability = availability
            presenter?.didReceiveTaoFunding(nil)
            fetchTaoRoutes()
        }
    }

    func cancelQuickPickSnapshot() { quickPickCallStore.cancel() }

    func loadBlockTime() {
        execute(
            wrapper: blockTimeOperationFactory.createExpectedBlockTimeWrapper(from: runtimeProvider),
            inOperationQueue: operationQueue,
            runningCallbackIn: .main
        ) { [weak self] result in
            switch result {
            case let .success(blockTime):
                self?.presenter?.didReceiveBlockTime(blockTime)
            case let .failure(error):
                self?.logger.error("Block time fetch failed: \(error)")
            }
        }
    }

    func loadQuickPickSnapshot(for order: SubtensorQuickPickOrder, selectedRef: SubtensorSubnetRef?) {
        quickPickCallStore.cancel()
        let catalogueWrapper = catalogueOperationFactory.createCatalogueWrapper()
        let apyWrapper = order == .apy ? maxApyOperationFactory.createMaxApyWrapper() : .createWithResult([:])
        let subnetsOperationFactory = subnetsOperationFactory
        let snapshotWrapper: CompoundOperationWrapper<SubtensorQuickPickSnapshot> =
            OperationCombiningService.compoundNonOptionalWrapper(operationQueue: operationQueue) {
                let catalogue = try catalogueWrapper.targetOperation.extractNoCancellableResultData()
                let apy = try apyWrapper.targetOperation.extractNoCancellableResultData()
                let ref = try selectedRef ?? SubtensorQuickPickVisit.select(order: order, from: catalogue, apy: apy)

                return subnetsOperationFactory.createSubnetInfoWrapper(for: ref.netuid).mapped {
                    SubtensorQuickPickSnapshot(ref: ref, info: $0)
                }
            }
        snapshotWrapper.addDependency(wrapper: catalogueWrapper)
        snapshotWrapper.addDependency(wrapper: apyWrapper)
        executeCancellable(
            wrapper: snapshotWrapper.insertingHead(
                operations: catalogueWrapper.allOperations + apyWrapper.allOperations
            ),
            inOperationQueue: operationQueue,
            backingCallIn: quickPickCallStore,
            runningCallbackIn: .main
        ) { [weak self] result in
            if case let .failure(error) = result {
                self?.logger.warning("Subtensor quick pick snapshot unavailable for the setup: \(error)")
            }

            self?.presenter?.didReceiveQuickPickSnapshot(result)
        }
    }

    func presetValidator(on subnet: SubtensorSubnetRef, existingHotkey: AccountId?) {
        let wrapper = presetOperationFactory.createPresetWrapper(for: subnet, existingHotkey: existingHotkey)

        provideValidator(using: wrapper, subnet: subnet)
    }

    func loadLockedValidator(_ hotkey: AccountId, on subnet: SubtensorSubnetRef) {
        let wrapper = presetOperationFactory.createLockedWrapper(for: hotkey, subnet: subnet)

        provideValidator(using: wrapper, subnet: subnet)
    }

    func loadHeldValidators(_ hotkeys: [AccountId], on subnet: SubtensorSubnetRef) {
        heldValidatorsCallStore.cancel()

        executeCancellable(
            wrapper: directoryOperationFactory.createListedDetailsWrapper(for: hotkeys, subnet: subnet),
            inOperationQueue: operationQueue,
            backingCallIn: heldValidatorsCallStore,
            runningCallbackIn: .main
        ) { [weak self] result in
            switch result {
            case let .success(validators):
                self?.presenter?.didReceiveHeldValidators(validators, hotkeys: hotkeys)
            case let .failure(error):
                self?.logger.warning("Subtensor held validators unavailable: \(error)")
                self?.presenter?.didFailHeldValidators(for: hotkeys)
            }
        }
    }

    func loadSubnet(netuid: UInt16) {
        subnetCallStore.cancel()

        executeCancellable(
            wrapper: subnetsOperationFactory.createSubnetInfoWrapper(for: netuid),
            inOperationQueue: operationQueue,
            backingCallIn: subnetCallStore,
            runningCallbackIn: .main
        ) { [weak self] result in
            switch result {
            case let .success(info):
                guard
                    let subnet = info.subnets.first(where: { $0.netuid == netuid }),
                    let price = info.prices[netuid] else {
                    self?.presenter?.didFailSubnet(SubtensorStakeSetupError.subnetUnavailable(netuid))
                    return
                }

                self?.presenter?.didReceiveSubnet(.subnet(info: subnet, price: price))
            case let .failure(error):
                self?.presenter?.didFailSubnet(error)
            }
        }
    }

    func loadYields(netuid: UInt16) {
        yieldsCallStore.cancel()

        let yieldOperationFactory = yieldOperationFactory

        load(
            yieldOperationFactory.createAlphaYieldsWrapper(for: netuid),
            cached: { yieldOperationFactory.cachedAlphaYields(for: netuid).value },
            in: yieldsCallStore,
            label: "setup yields on netuid \(netuid)",
            deliver: { [weak self] in
                self?.presenter?.didReceiveYields($0, netuid: netuid)
            }
        )
    }

    func loadRankingView() {
        rankingCallStore.cancel()

        let recommendationOperationFactory = recommendationOperationFactory

        loadCached({
            recommendationOperationFactory.cachedRankedSubnets()
        }, in: rankingCallStore, then: { [weak self] cached in
            if let rankingView = cached.value {
                self?.presenter?.didReceiveRankingView(rankingView)
            }

            self?.loadRemoteRankingView(keepingExpiredSeed: !cached.isFresh && cached.value != nil)
        })
    }

    func saveSlippage(_ tolerance: BigRational) {
        earnSettings.slippageTolerance = tolerance
    }
}

enum SubtensorStakeSetupError: Error {
    case subnetUnavailable(UInt16)
}
