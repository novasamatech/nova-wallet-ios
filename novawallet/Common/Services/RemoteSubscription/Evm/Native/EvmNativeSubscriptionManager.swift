import Foundation
import SubstrateSdk
import BigInt

final class EvmNativeSubscriptionManager {
    let chainId: ChainModel.Id
    let params: EvmNativeBalanceSubscriptionRequest
    let connection: JSONRPCEngine
    let logger: LoggerProtocol?
    let serviceFactory: EvmBalanceUpdateServiceFactoryProtocol
    let eventCenter: EventCenterProtocol?

    private let mutex = NSLock()
    private var syncService: ApplicationServiceProtocol?
    private var subscriptionId: UInt16?
    private var session: UUID?
    private var activeUpdate: UUID?
    private var pendingBlockNumber: BigUInt?
    private var historyBlocks: [BigUInt] = []

    private static let historyHeadLimit = 5

    init(
        chainId: ChainModel.Id,
        params: EvmNativeBalanceSubscriptionRequest,
        serviceFactory: EvmBalanceUpdateServiceFactoryProtocol,
        connection: JSONRPCEngine,
        eventCenter: EventCenterProtocol?,
        logger: LoggerProtocol?
    ) {
        self.chainId = chainId
        self.params = params
        self.serviceFactory = serviceFactory
        self.connection = connection
        self.eventCenter = eventCenter
        self.logger = logger
    }

    deinit {
        unsubscribe()
    }
}

private extension EvmNativeSubscriptionManager {
    var coalescesHeads: Bool { chainId == KnowChainId.ethereum }

    func notifyBalanceUpdateIfNeeded() {
        guard let eventCenter else {
            return
        }

        guard let accountId = try? params.holder.toAccountId(using: .ethereum) else {
            return
        }

        let event = AssetBalanceChanged(
            chainAssetId: ChainAssetId(chainId: chainId, assetId: params.assetId),
            accountId: accountId,
            changes: nil,
            block: nil
        )

        eventCenter.notify(with: event)
    }

    func recordHistoryHead(_ blockNumber: BigUInt) {
        guard coalescesHeads, params.transactionHistoryUpdater != nil else {
            return
        }

        historyBlocks.removeAll { $0 == blockNumber }
        historyBlocks.append(blockNumber)
        if historyBlocks.count > Self.historyHeadLimit + 1 {
            historyBlocks.removeFirst()
        }
    }

    func didCompleteUpdate(_ update: UUID, for blockNumber: BigUInt, hasChanges: Bool?) {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        guard activeUpdate == update else {
            return
        }

        activeUpdate = nil
        syncService = nil

        if hasChanges != nil {
            historyBlocks.removeAll { $0 == blockNumber }
        }

        if hasChanges == true {
            notifyBalanceUpdateIfNeeded()
            params.transactionHistoryUpdater?.processEvmNativeTransactions(from: blockNumber)
            for observedBlock in historyBlocks.suffix(Self.historyHeadLimit) {
                params.transactionHistoryUpdater?.processEvmNativeTransactions(from: observedBlock)
            }
        }

        if hasChanges == true || pendingBlockNumber == nil {
            historyBlocks.removeAll()
        }

        if let pendingBlockNumber {
            self.pendingBlockNumber = nil
            startUpdate(for: pendingBlockNumber)
        }
    }

    func startUpdate(for blockNumber: BigUInt) {
        let update = UUID()
        activeUpdate = update
        recordHistoryHead(blockNumber)

        do {
            let block = EvmBalanceUpdateBlock(
                updateDetectedAt: .exact(blockNumber),
                fetchRequestedAt: .latest
            )

            syncService = try serviceFactory.createNativeBalanceUpdateService(
                for: params.holder,
                chainAssetId: .init(chainId: chainId, assetId: params.assetId),
                block: block
            ) { [weak self] hasChanges in
                self?.didCompleteUpdate(update, for: blockNumber, hasChanges: hasChanges)
            }

            syncService?.setup()
        } catch {
            activeUpdate = nil
            historyBlocks.removeAll()
            logger?.error("Can't create service for EVM block \(blockNumber.toHexString()) \(chainId): \(error)")
        }
    }

    func didReceiveHead(_ blockNumber: BigUInt, session: UUID) {
        mutex.lock()

        guard self.session == session else {
            mutex.unlock()
            return
        }

        logger?.debug("Did receive new evm block: \(blockNumber) \(chainId)")
        eventCenter?.notify(with: EvmNewHeadReceived(chainId: chainId))

        if coalescesHeads, activeUpdate != nil {
            pendingBlockNumber = blockNumber
            recordHistoryHead(blockNumber)
            let activeService = syncService as? EvmNativeHeadUpdateProtocol
            mutex.unlock()

            activeService?.expireUnansweredReadIfNeeded()
            return
        }

        if let previousService = syncService {
            activeUpdate = nil
            syncService = nil
            mutex.unlock()

            previousService.throttle()

            mutex.lock()
            guard self.session == session, activeUpdate == nil else {
                mutex.unlock()
                return
            }
        }

        startUpdate(for: blockNumber)
        mutex.unlock()
    }

    func performSubscription(session: UUID) {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        guard self.session == session, subscriptionId == nil else {
            return
        }

        syncService = nil

        do {
            typealias HeadUpdate = JSONRPCSubscriptionUpdate<EvmSubscriptionMessage.NewHeadsUpdate>
            let updateClosure: (HeadUpdate) -> Void = { [weak self] update in
                self?.didReceiveHead(update.params.result.blockNumber, session: session)
            }

            let failureClosure: (Error, Bool) -> Void = { [weak self] error, unsubscribed in
                self?.logger?.error("Did receive subscription error: \(error) \(unsubscribed)")
            }

            subscriptionId = try connection.subscribe(
                EvmSubscriptionMessage.subscribeMethod,
                params: EvmSubscriptionMessage.NewHeadsParams(),
                unsubscribeMethod: EvmSubscriptionMessage.unsubscribeMethod,
                updateClosure: updateClosure,
                failureClosure: failureClosure
            )

            logger?.debug("Did create evm native balance subscription: \(params.holder) \(chainId)")
        } catch {
            self.session = nil
            logger?.error("Can't create evm subscription: \(chainId)")
        }
    }

    func unsubscribe() {
        mutex.lock()

        let previousService = syncService
        let previousSubscriptionId = subscriptionId
        session = nil
        subscriptionId = nil
        syncService = nil
        activeUpdate = nil
        pendingBlockNumber = nil
        historyBlocks.removeAll()

        mutex.unlock()

        previousService?.throttle()

        if let previousSubscriptionId {
            connection.cancelForIdentifier(previousSubscriptionId)
        }
    }

    func subscribe() throws {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        guard session == nil else {
            return
        }

        let newSession = UUID()
        let block = EvmBalanceUpdateBlock(updateDetectedAt: nil, fetchRequestedAt: .latest)
        syncService = try serviceFactory.createNativeBalanceUpdateService(
            for: params.holder,
            chainAssetId: .init(chainId: chainId, assetId: params.assetId),
            block: block
        ) { [weak self] _ in
            self?.performSubscription(session: newSession)
        }

        session = newSession
        syncService?.setup()
    }
}

extension EvmNativeSubscriptionManager: EvmRemoteSubscriptionProtocol {
    func start() throws {
        try subscribe()
    }

    func stop() throws {
        unsubscribe()
    }
}
