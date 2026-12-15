import Foundation
import NovaAuth
import Operation_iOS
import Starscream

enum EvmRpcProxySocketError: Error {
    case upgradeRefused(status: Int)
}

final class EvmRpcProxySocketEngine {
    private enum Constants {
        static let goingAway = 1001
        static let connectTimeout: TimeInterval = 10
    }

    private let context: NovaAuthContext
    private let client: NovaAuthSocketClientProtocol
    private let path: String
    private let operationQueue: OperationQueue

    private let mutex = NSLock()
    private let eventQueue = DispatchQueue(label: "io.novawallet.evmRpcProxySocket")
    private weak var delegate: EngineDelegate?
    private var generation: UInt64 = 0
    private let openCall = CancellableCallStore()
    private var deadline: DispatchWorkItem?
    private var socket: NovaAuthSocketProtocol?

    init(
        context: NovaAuthContext,
        client: NovaAuthSocketClientProtocol,
        path: String,
        operationQueue: OperationQueue
    ) {
        self.context = context
        self.client = client
        self.path = path
        self.operationQueue = operationQueue
    }

    deinit {
        invalidate(closeCode: Constants.goingAway)
    }
}

private extension EvmRpcProxySocketEngine {
    @discardableResult
    func invalidate(closeCode: Int) -> UInt64 {
        mutex.lock()

        generation &+= 1
        let nextGeneration = generation
        let previousCall = openCall.operatingCall
        let previousDeadline = deadline
        let previousSocket = socket
        openCall.clear()
        deadline = nil
        socket = nil

        mutex.unlock()

        previousDeadline?.cancel()
        previousCall?.cancel()
        previousSocket?.close(code: closeCode)
        return nextGeneration
    }

    func createOpenWrapper() -> CompoundOperationWrapper<NovaAuthSocketOpening> {
        do {
            let request = try NovaAuthRequest(
                context: context,
                method: .get,
                path: path,
                queryItems: [],
                body: nil,
                contentType: nil,
                intent: .background
            )

            return client.createSocketWrapper(for: request)
        } catch {
            return .createWithError(error)
        }
    }

    func didTimeout(generation attempt: UInt64) {
        mutex.lock()

        guard generation == attempt, let call = openCall.operatingCall else {
            mutex.unlock()
            return
        }

        openCall.clear()
        deadline = nil

        mutex.unlock()

        call.cancel()
        emit(.error(URLError(.timedOut)), generation: attempt)
    }

    static func closeIfOpened(_ result: Result<NovaAuthSocketOpening, Error>) {
        if case let .success(.opened(socket)) = result {
            socket.close(code: Constants.goingAway)
        }
    }

    func didComplete(_ result: Result<NovaAuthSocketOpening, Error>, generation attempt: UInt64) {
        mutex.lock()

        guard generation == attempt, openCall.hasCall else {
            mutex.unlock()
            Self.closeIfOpened(result)
            return
        }

        openCall.clear()
        deadline?.cancel()
        deadline = nil
        if case let .success(.opened(openedSocket)) = result {
            socket = openedSocket
        }

        mutex.unlock()

        switch result {
        case let .success(.opened(openedSocket)):
            openedSocket.startReceiving(on: eventQueue) { [weak self] event in
                self?.didReceive(event, generation: attempt)
            }
            emit(.connected([:]), generation: attempt)
        case let .success(.refused(response)):
            let error = EvmRpcProxySocketError.upgradeRefused(status: response.response.statusCode)
            emit(.error(error), generation: attempt)
        case let .failure(error):
            emit(.error(error), generation: attempt)
        }
    }

    func didReceive(_ event: NovaAuthSocketEvent, generation attempt: UInt64) {
        mutex.lock()

        guard generation == attempt, let activeSocket = socket else {
            mutex.unlock()
            return
        }

        let mappedEvent: WebSocketEvent
        switch event {
        case let .message(.text(text)):
            mappedEvent = .text(text)
        case let .message(.binary(data)):
            mappedEvent = .binary(data)
        case let .closed(code, reason):
            socket = nil
            let message = reason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            mappedEvent = .disconnected(message, UInt16(clamping: code))
        case let .failed(error):
            socket = nil
            mappedEvent = .error(error)
        }

        mutex.unlock()

        withExtendedLifetime(activeSocket) {
            emit(mappedEvent, generation: attempt)
        }
    }

    func emit(_ event: WebSocketEvent, generation attempt: UInt64) {
        mutex.lock()
        let currentDelegate = generation == attempt ? delegate : nil
        mutex.unlock()

        currentDelegate?.didReceive(event: event)
    }

    func send(_ message: NovaAuthSocketMessage, completion: (() -> Void)?) {
        guard let socket = mutex.withLock({ self.socket }) else {
            completion?()
            return
        }

        socket.send(message) { _ in completion?() }
    }
}

extension EvmRpcProxySocketEngine: Engine {
    func register(delegate: EngineDelegate) {
        mutex.withLock {
            self.delegate = delegate
        }
    }

    func start(request: URLRequest) {
        let attempt = invalidate(closeCode: Constants.goingAway)
        let wrapper = createOpenWrapper()
        let timeout = request.timeoutInterval
        let interval = timeout > 0 && timeout.isFinite ? timeout : Constants.connectTimeout
        let timeoutWork = DispatchWorkItem { [weak self] in
            self?.didTimeout(generation: attempt)
        }

        mutex.lock()

        guard generation == attempt else {
            mutex.unlock()
            wrapper.cancel()
            Self.closeIfOpened(Result { try wrapper.targetOperation.extractNoCancellableResultData() })
            return
        }

        openCall.store(call: wrapper)
        deadline = timeoutWork
        eventQueue.asyncAfter(deadline: .now() + interval, execute: timeoutWork)

        execute(
            wrapper: wrapper,
            inOperationQueue: operationQueue,
            runningCallbackIn: eventQueue
        ) { [weak self] result in
            guard let self else {
                Self.closeIfOpened(result)
                return
            }

            didComplete(result, generation: attempt)
        }

        mutex.unlock()
    }

    func stop(closeCode: UInt16) {
        invalidate(closeCode: Int(closeCode))
    }

    func forceStop() {
        invalidate(closeCode: Constants.goingAway)
    }

    func write(string: String, completion: (() -> Void)?) {
        send(.text(string), completion: completion)
    }

    func write(data: Data, opcode: FrameOpCode, completion: (() -> Void)?) {
        switch opcode {
        case .textFrame:
            guard let text = String(data: data, encoding: .utf8) else {
                completion?()
                return
            }

            write(string: text, completion: completion)
        case .binaryFrame:
            send(.binary(data), completion: completion)
        case .ping:
            guard let socket = mutex.withLock({ self.socket }) else {
                completion?()
                return
            }

            socket.sendPing { _ in completion?() }
        default:
            completion?()
        }
    }
}
