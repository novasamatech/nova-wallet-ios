import Operation_iOS
import SubstrateSdk
import Foundation

protocol NodePingOperationFactoryProtocol {
    func createWrapper(
        for chain: ChainModel,
        connection: ChainConnection
    ) -> CompoundOperationWrapper<Int>
}

final class NodePingOperationFactory: NodePingOperationFactoryProtocol {
    private let timeout: TimeInterval

    init(timeout: TimeInterval = TimeInterval(JSONRPCTimeout.singleNode)) {
        self.timeout = timeout
    }

    func createWrapper(
        for chain: ChainModel,
        connection: ChainConnection
    ) -> CompoundOperationWrapper<Int> {
        let operation = NodePingOperation(chain: chain, connection: connection, timeout: timeout)
        return CompoundOperationWrapper(targetOperation: operation)
    }
}

final class NodePingOperation: BaseOperation<Int> {
    // All probes use the same serial owner so replacement cannot overtake cancellation.
    static let queue = DispatchQueue(label: "io.novawallet.node-ping")

    private let chain: ChainModel
    private weak var connection: ChainConnection?
    private let timeout: TimeInterval
    private var cancellationRequested = false
    private var requestId: UInt16?
    private weak var pendingCallback: NSObject?
    private var completion: ((Result<Int, Error>) -> Void)?

    init(chain: ChainModel, connection: ChainConnection, timeout: TimeInterval) {
        self.chain = chain
        self.connection = connection
        self.timeout = timeout
        super.init()
    }

    override func performAsync(_ callback: @escaping (Result<Int, Error>) -> Void) throws {
        Self.queue.async { [self] in
            completion = callback
            if cancellationRequested {
                cancelOnQueue()
                return
            }

            do {
                guard let connection else { throw JSONRPCEngineError.clientCancelled }
                if chain.isEthereumBased, chain.noSubstrateRuntime {
                    let holder = AccountId.zeroAccountId(
                        of: ChainModel.getAccountIdSize(for: .ethereum)
                    ).toHex(includePrefix: true)
                    let params = EvmBalanceMessage.Params(holder: holder, block: .latest)
                    try send(connection, EvmBalanceMessage.method, params, response: String.self)
                } else {
                    let key = try StorageKeyFactory().accountInfoKeyForId(
                        AccountId.zeroAccountId(of: chain.accountIdSize)
                    )
                    let params = StorageQuery(keys: [key], blockHash: nil)
                    try send(connection, RPCMethod.queryStorageAt, params, response: [StorageUpdate].self)
                }
            } catch {
                finishPing(.failure(error))
            }
        }
    }

    override func cancel() {
        Self.queue.async { self.cancelOnQueue() }
    }

    private func cancelOnQueue() {
        // BaseOperation.cancel() marks even a not-yet-started operation finished.
        cancellationRequested = true
        guard completion != nil else { return }
        completion = nil
        cancelRequest()
        super.cancel()
    }

    private func send<P: Encodable, T: Decodable>(
        _ engine: ChainConnection,
        _ method: String,
        _ params: P,
        response _: T.Type
    ) throws {
        let start = CFAbsoluteTimeGetCurrent()
        // The SDK can discard a completion and reuse its ID without notifying us.
        let token = NSObject()
        pendingCallback = token
        requestId = try engine.callMethod(
            method,
            params: params,
            options: .init(resendOnReconnect: false)
        ) { [weak self, token] (result: Result<T, Error>) in
            withExtendedLifetime(token) {
                Self.queue.async { [weak self] in
                    self?.finishPing(result.map { _ in (CFAbsoluteTimeGetCurrent() - start).milliseconds })
                }
            }
        }

        Self.queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
            guard let self, completion != nil else { return }
            cancelRequest()
            finishPing(.failure(URLError(.timedOut)))
        }
    }

    private func cancelRequest() {
        guard let identifier = requestId else { return }
        requestId = nil
        if pendingCallback != nil {
            connection?.cancelForIdentifier(identifier)
        }
    }

    private func finishPing(_ result: Result<Int, Error>) {
        requestId = nil
        let callback = completion
        completion = nil
        callback?(result)
    }
}
