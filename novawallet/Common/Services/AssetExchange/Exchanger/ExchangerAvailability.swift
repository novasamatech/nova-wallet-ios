import Foundation
import Foundation_iOS
import NovaAuth
import Operation_iOS

enum ExchangerRegionState: Equatable {
    case none
    case available
    case refused
}

struct ExchangerAvailabilityState: Equatable {
    let region: ExchangerRegionState
    let catalogue: ExchangerAssetList?
    var isRefreshing = false
}

protocol ExchangerAvailabilityProtocol: AnyObject {
    func refresh()
    func refreshCatalogueIfStale()
    func refuseRegion(for sendMark: ExchangerSendMark)

    func subscribe(
        _ target: AnyObject,
        notifyingIn queue: DispatchQueue,
        onChange: @escaping (ExchangerAvailabilityState) -> Void
    )

    func unsubscribe(_ target: AnyObject)
}

final class ExchangerAvailability {
    static let shared = ExchangerAvailability(
        client: ExchangerApiClient.shared,
        applicationHandler: ApplicationHandler(),
        operationQueue: OperationManagerFacade.sharedDefaultQueue,
        timeProvider: MonotonicClock.now,
        logger: Logger.shared
    )

    let client: ExchangerApiClientProtocol
    let applicationHandler: ApplicationHandlerProtocol
    let operationQueue: OperationQueue
    let timeProvider: () -> TimeInterval
    let logger: LoggerProtocol

    private let mutex = NSLock()
    private let state = Observable(state: ExchangerAvailabilityState(region: .none, catalogue: nil))
    private var isStarted = false
    private var isCatalogueLoading = false
    private var pendingChecks = 0
    private var appliedCheck: UInt64 = 0

    init(
        client: ExchangerApiClientProtocol,
        applicationHandler: ApplicationHandlerProtocol,
        operationQueue: OperationQueue,
        timeProvider: @escaping () -> TimeInterval,
        logger: LoggerProtocol
    ) {
        self.client = client
        self.applicationHandler = applicationHandler
        self.operationQueue = operationQueue
        self.timeProvider = timeProvider
        self.logger = logger

        applicationHandler.delegate = self
    }
}

// MARK: Private

private extension ExchangerAvailability {
    func sendCheck(intent: NovaAuthDemandIntent) {
        mutex.lock()
        pendingChecks += 1
        state.state.isRefreshing = true
        mutex.unlock()

        let sendMark = ExchangerSendMark()
        let checkWrapper = client.createRegionCheckWrapper(intent: intent, sendMark: sendMark)

        let applyOperation = ClosureOperation<Void> { [weak self] in
            let answer = try? checkWrapper.targetOperation.extractNoCancellableResultData()
            self?.apply(answer: answer ?? .inconclusive, for: sendMark, completingCheck: true)
        }

        applyOperation.addDependency(checkWrapper.targetOperation)

        let wrapper = checkWrapper.insertingTail(operation: applyOperation)
        operationQueue.addOperations(wrapper.allOperations, waitUntilFinished: false)
    }

    func apply(catalogueResult result: Result<ExchangerAssetList, Error>) {
        mutex.lock()
        defer { mutex.unlock() }

        isCatalogueLoading = false

        let catalogue: ExchangerAssetList?

        switch result {
        case let .success(list):
            catalogue = list
        case let .failure(error):
            logger.warning("Exchanger catalogue unavailable: \(error)")
            catalogue = nil
        }

        state.state = ExchangerAvailabilityState(
            region: state.state.region, catalogue: catalogue, isRefreshing: pendingChecks > 0
        )
    }

    func loadCatalogue(intent: NovaAuthDemandIntent, refetchingStaleCopy: Bool) {
        mutex.lock()

        let needsCatalogue = state.state.catalogue.map {
            refetchingStaleCopy && timeProvider() >= $0.freshUntil
        } ?? true

        guard !isCatalogueLoading, needsCatalogue else {
            mutex.unlock()
            return
        }

        isCatalogueLoading = true
        state.state.isRefreshing = true

        mutex.unlock()

        let loadWrapper = client.createAssetsWrapper(intent: intent)

        let applyOperation = ClosureOperation<Void> { [weak self] in
            self?.apply(catalogueResult: Result { try loadWrapper.targetOperation.extractNoCancellableResultData() })
        }

        applyOperation.addDependency(loadWrapper.targetOperation)

        let wrapper = loadWrapper.insertingTail(operation: applyOperation)
        operationQueue.addOperations(wrapper.allOperations, waitUntilFinished: false)
    }
}

// MARK: ExchangerAvailabilityProtocol

extension ExchangerAvailability: ExchangerAvailabilityProtocol {
    func apply(answer: ExchangerRegionAnswer, for sendMark: ExchangerSendMark, completingCheck: Bool = false) {
        mutex.lock()
        defer { mutex.unlock() }

        if completingCheck {
            pendingChecks -= 1
        }

        let isRefreshing = pendingChecks > 0 || isCatalogueLoading
        let checkNumber = sendMark.requestNumber

        guard checkNumber > appliedCheck else {
            state.state.isRefreshing = isRefreshing
            return
        }

        if answer != .inconclusive {
            appliedCheck = checkNumber
        }

        let current = state.state

        let region: ExchangerRegionState = switch answer {
        case .available:
            .available
        case .refused:
            .refused
        case .inconclusive:
            current.region == .available ? .none : current.region
        }

        if region != current.region {
            logger.debug("Exchanger region: \(region)")
        }

        state.state = ExchangerAvailabilityState(
            region: region, catalogue: current.catalogue, isRefreshing: isRefreshing
        )
    }

    func refresh() {
        mutex.lock()
        isStarted = true
        mutex.unlock()

        sendCheck(intent: .userDriven)
        refreshCatalogueIfStale()
    }

    func refreshCatalogueIfStale() {
        loadCatalogue(intent: .userDriven, refetchingStaleCopy: true)
    }

    func refuseRegion(for sendMark: ExchangerSendMark) {
        apply(answer: .refused, for: sendMark)
    }

    func subscribe(
        _ target: AnyObject,
        notifyingIn queue: DispatchQueue,
        onChange: @escaping (ExchangerAvailabilityState) -> Void
    ) {
        mutex.lock()
        defer { mutex.unlock() }

        state.addObserver(with: target, sendStateOnSubscription: true, queue: queue) { _, newState in
            onChange(newState)
        }
    }

    func unsubscribe(_ target: AnyObject) {
        mutex.lock()
        defer { mutex.unlock() }

        state.removeObserver(by: target)
    }
}

// MARK: ApplicationHandlerDelegate

extension ExchangerAvailability: ApplicationHandlerDelegate {
    func didReceiveWillEnterForeground(notification _: Notification) {
        mutex.lock()
        let isStarted = isStarted
        mutex.unlock()

        guard isStarted else {
            return
        }

        sendCheck(intent: .background)
        loadCatalogue(intent: .background, refetchingStaleCopy: false)
    }
}
