import Foundation
import Operation_iOS
import SubstrateSdk

protocol EvmRemoteSubscriptionProtocol {
    func start() throws

    func stop() throws
}

// All state except Callback is accessed under the owning sync service's mutex.
final class EvmBalanceRead {
    typealias Request<Value> = (JSONRPCEngine, @escaping (Result<Value, Error>) -> Void) throws -> [UInt16]

    private final class Callback {
        private let lock = NSLock()
        private var onDrop: (() -> Void)?

        var isPending: Bool { lock.withLock { onDrop != nil } }

        init(onDrop: @escaping () -> Void) {
            self.onDrop = onDrop
        }

        func disarm() {
            lock.withLock { onDrop = nil }
        }

        deinit {
            onDrop?()
        }
    }

    private let chainId: ChainModel.Id
    private let registry: ChainRegistryProtocol?
    private let observer = NSObject()
    private let now: () -> ContinuousClock.Instant
    private var socketDeadline: ContinuousClock.Instant?
    private var connection: JSONRPCEngine?
    private var generation: UUID?
    private var identifiers: [UInt16] = []
    private weak var callback: Callback?

    init(
        connection: JSONRPCEngine,
        chainId: ChainModel.Id,
        registry: ChainRegistryProtocol,
        now: @escaping () -> ContinuousClock.Instant = { .now }
    ) {
        self.now = now
        self.connection = connection
        self.chainId = chainId
        self.registry = chainId == KnowChainId.ethereum ? registry : nil
    }

    deinit {
        if generation != nil {
            registry?.chainsUnsubscribe(observer)
        }
    }

    func start<Value>(
        on queue: DispatchQueue,
        locking mutex: NSLock,
        request: @escaping Request<Value>,
        completion: @escaping (Result<Value, Error>) -> Void
    ) {
        // A scheduled retry may run after a switch while no read was observing the registry.
        guard let connection = connection ?? registry?.getOneShotConnection(for: chainId) else {
            completion(.failure(ChainRegistryError.connectionUnavailable))
            return
        }

        self.connection = connection
        let current = UUID()
        generation = current

        let restart = { [weak self] in
            guard let self else { return }
            start(on: queue, locking: mutex, request: request, completion: completion)
        }

        registry?.chainsSubscribe(
            observer,
            runningInQueue: queue,
            filterStrategy: .chainId(chainId)
        ) { [weak self] changes in
            guard changes.last?.item?.syncMode.enabled() == true else { return }

            mutex.withLock {
                guard let self, self.generation == current, self.replaceConnectionIfNeeded() else { return }
                restart()
            }
        }

        let receive: (Result<Value, Error>) -> Void = { [weak self] result in
            dispatchInConcurrent(queue: queue, locking: mutex) { [weak self] in
                guard let self, generation == current else { return }

                // A reply may be queued before the registry delivers the change.
                if replaceConnectionIfNeeded() {
                    restart()
                } else {
                    clear()
                    completion(result)
                }
            }
        }

        let token = Callback { receive(.failure(JSONRPCEngineError.emptyResult)) }
        callback = token
        if connection is ChainConnection {
            socketDeadline = now().advanced(by: .seconds(JSONRPCTimeout.singleNode))
        }

        do {
            identifiers = try request(connection) { result in
                token.disarm()
                receive(result)
            }
        } catch {
            token.disarm()
            clear()
            completion(.failure(error))
        }
    }

    func expireOverdueSocketRead() -> Bool {
        guard let socketDeadline, now() >= socketDeadline, callback?.isPending == true else { return false }

        clear()
        return true
    }

    func cancel() {
        guard generation != nil, let connection else { return }
        let pending = identifiers
        clear()

        // The SDK may already have released the callback and reused its identifiers.
        if callback?.isPending == true {
            connection.cancelForIdentifiers(pending)
        }
    }

    // On replacement or expiry invalidate only our generation. The SDK can reuse a request ID
    // before delivering its callback, so cancelling by ID here could stop an unrelated request.
    private func clear() {
        guard generation != nil else { return }
        generation = nil
        socketDeadline = nil
        identifiers = []
        if let registry {
            connection = nil
            registry.chainsUnsubscribe(observer)
        }
    }

    private func replaceConnectionIfNeeded() -> Bool {
        guard let current = registry?.getOneShotConnection(for: chainId), current !== connection else {
            return false
        }

        clear()
        connection = current
        return true
    }
}
