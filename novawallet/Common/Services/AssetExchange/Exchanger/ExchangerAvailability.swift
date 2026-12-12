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
}

protocol ExchangerAvailabilityProtocol: AnyObject {
    func refresh()
    func refreshCatalogueIfStale()
    func refuseRegion()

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
    private var sentChecks: UInt64 = 0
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
    func nextCheckNumber() -> UInt64 {
        mutex.lock()
        defer { mutex.unlock() }

        sentChecks += 1
        return sentChecks
    }

    func sendCheck(intent: NovaAuthDemandIntent) {
        let checkNumber = nextCheckNumber()
        let checkWrapper = client.createRegionCheckWrapper(intent: intent)

        let applyOperation = ClosureOperation<Void> { [weak self] in
            let answer = try checkWrapper.targetOperation.extractNoCancellableResultData()
            self?.apply(answer: answer, checkNumber: checkNumber)
        }

        applyOperation.addDependency(checkWrapper.targetOperation)

        let wrapper = checkWrapper.insertingTail(operation: applyOperation)
        operationQueue.addOperations(wrapper.allOperations, waitUntilFinished: false)
    }

    func apply(answer: ExchangerRegionAnswer, checkNumber: UInt64) {
        mutex.lock()
        defer { mutex.unlock() }

        guard checkNumber > appliedCheck else {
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

        state.state = ExchangerAvailabilityState(region: region, catalogue: current.catalogue)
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

        state.state = ExchangerAvailabilityState(region: state.state.region, catalogue: catalogue)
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

    func refuseRegion() {
        apply(answer: .refused, checkNumber: nextCheckNumber())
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
