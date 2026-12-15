import Foundation
import Operation_iOS

protocol NovaAuthSocketTransportProtocol: AnyObject {
    func createOpenWrapper(
        for request: URLRequest,
        beforeSend: @escaping () throws -> Void
    ) -> CompoundOperationWrapper<NovaAuthSocketOpening>
}

final class NovaAuthSocketTransport: NovaAuthSocketTransportProtocol {
    // Leave room for the engine's 30 s pings and keep the default resource timeout for long-lived sockets.
    private static let idleTimeout: TimeInterval = 90

    func createOpenWrapper(
        for request: URLRequest,
        beforeSend: @escaping () throws -> Void
    ) -> CompoundOperationWrapper<NovaAuthSocketOpening> {
        let operation = NovaAuthWaiterOperation<NovaAuthSocketOpening> { cancellation, completion in
            let upgrade: URLRequest
            let httpsURL: URL
            do {
                try beforeSend()
                guard let url = request.url else { throw NovaAuthError.invalidRequest }
                httpsURL = url
                upgrade = try Self.upgradeRequest(request, url: url)
            } catch {
                completion(.failure(error))
                return
            }

            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpShouldSetCookies = false
            configuration.httpCookieStorage = nil
            configuration.urlCredentialStorage = nil
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.timeoutIntervalForRequest = Self.idleTimeout
            let delegate = NovaAuthWebSocketDelegate(httpsURL: httpsURL)
            let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
            let task = session.webSocketTask(with: upgrade)
            task.maximumMessageSize = 16 * 1024 * 1024
            let socket = NovaAuthWebSocket(session: session, task: task) { [weak cancellation] result in
                if case let .success(.opened(socket)) = result {
                    cancellation?.install { [weak socket] in socket?.close(code: 1001) }
                } else {
                    cancellation?.release()
                }
                if cancellation?.isCancelled == false { completion(result) }
            }
            delegate.socket = socket
            cancellation.install { socket.close(code: 1001) }
            socket.resume()
        }
        return CompoundOperationWrapper(targetOperation: operation)
    }

    static func refusedResponse(_ response: HTTPURLResponse, httpsURL: URL) -> NovaAuthResponse? {
        guard response.statusCode != 101, let url = response.url,
              url.scheme == "wss" || url.scheme == "https",
              url.host == httpsURL.host, url.port == httpsURL.port,
              url.user == nil, url.password == nil else { return nil }
        let headers = response.allHeaderFields.reduce(into: [String: String]()) { headers, field in
            headers[String(describing: field.key)] = String(describing: field.value)
        }
        guard let rebuilt = HTTPURLResponse(
            url: httpsURL, statusCode: response.statusCode, httpVersion: nil, headerFields: headers
        ) else { return nil }
        return NovaAuthResponse(response: rebuilt, body: Data())
    }

    private static func upgradeRequest(_ request: URLRequest, url: URL) throws -> URLRequest {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.scheme = "wss"
        guard let wssURL = components?.url else { throw NovaAuthError.invalidRequest }
        var upgrade = request
        upgrade.url = wssURL
        upgrade.timeoutInterval = idleTimeout
        upgrade.httpShouldHandleCookies = false
        return upgrade
    }
}

private final class NovaAuthWebSocketDelegate: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    weak var socket: NovaAuthWebSocket?
    private let httpsURL: URL

    init(httpsURL: URL) {
        self.httpsURL = httpsURL
    }

    func urlSession(_: URLSession, webSocketTask _: URLSessionWebSocketTask, didOpenWithProtocol _: String?) {
        socket?.didOpen()
    }

    func urlSession(
        _: URLSession, webSocketTask _: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?
    ) {
        socket?.didClose(code: closeCode, reason: reason)
    }

    func urlSession(_: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let refusal = (task.response as? HTTPURLResponse).flatMap {
            NovaAuthSocketTransport.refusedResponse($0, httpsURL: httpsURL)
        }
        socket?.didComplete(refusal: refusal, error: error)
    }

    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest _: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

private final class NovaAuthWebSocket: NovaAuthSocketProtocol {
    typealias OpeningCompletion = (Result<NovaAuthSocketOpening, Error>) -> Void

    private struct Receiver {
        let queue: DispatchQueue
        let handler: (NovaAuthSocketEvent) -> Void

        func deliver(_ event: NovaAuthSocketEvent) {
            queue.async { handler(event) }
        }
    }

    private let lock = NSLock()
    private let session: URLSession
    private let task: URLSessionWebSocketTask
    private var opening: OpeningCompletion?
    private var receiver: Receiver?
    private var pendingTerminalEvent: NovaAuthSocketEvent?
    private var terminated = false

    init(
        session: URLSession,
        task: URLSessionWebSocketTask,
        opening: @escaping OpeningCompletion
    ) {
        self.session = session
        self.task = task
        self.opening = opening
    }

    deinit { close(code: 1001) }

    func resume() {
        lock.novaAuthLocked {
            if !terminated { task.resume() }
        }
    }

    func didOpen() {
        let completion = lock.novaAuthLocked {
            defer { opening = nil }
            return opening
        }
        completion?(.success(.opened(self)))
    }

    func didClose(code: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        terminate(event: .closed(code: code.rawValue, reason: reason), openingResult: nil)
    }

    func didComplete(refusal: NovaAuthResponse?, error: Error?) {
        let failure = Self.transportError(error)
        let event: NovaAuthSocketEvent = task.closeCode == .invalid
            ? .failed(failure)
            : .closed(code: task.closeCode.rawValue, reason: task.closeReason)
        let result: Result<NovaAuthSocketOpening, Error> = refusal.map { .success(.refused($0)) } ?? .failure(failure)
        terminate(event: event, openingResult: result)
    }

    func startReceiving(on queue: DispatchQueue, handler: @escaping (NovaAuthSocketEvent) -> Void) {
        let shouldReceive = lock.novaAuthLocked {
            guard receiver == nil else { return false }
            let delivery = Receiver(
                queue: DispatchQueue(label: "NovaAuth.socket.events", target: queue),
                handler: handler
            )
            if terminated {
                if let pendingTerminalEvent { delivery.deliver(pendingTerminalEvent) }
                pendingTerminalEvent = nil
                return false
            }
            receiver = delivery
            return true
        }
        if shouldReceive { receiveNext() }
    }

    func send(_ message: NovaAuthSocketMessage, completion: @escaping (Error?) -> Void) {
        guard lock.novaAuthLocked({ !terminated }) else { return completion(NovaAuthError.cancelled) }
        let frame: URLSessionWebSocketTask.Message
        switch message {
        case let .text(text): frame = .string(text)
        case let .binary(data): frame = .data(data)
        }
        task.send(frame) { error in completion(error.map { Self.transportError($0) }) }
    }

    func sendPing(completion: @escaping (Error?) -> Void) {
        guard lock.novaAuthLocked({ !terminated }) else { return completion(NovaAuthError.cancelled) }
        task.sendPing { error in completion(error.map { Self.transportError($0) }) }
    }

    func close(code: Int) {
        let shouldClose = lock.novaAuthLocked {
            pendingTerminalEvent = nil
            guard !terminated else { return false }
            terminated = true
            opening = nil
            receiver = nil
            return true
        }
        guard shouldClose else { return }
        task.cancel(with: URLSessionWebSocketTask.CloseCode(rawValue: code) ?? .goingAway, reason: nil)
        session.finishTasksAndInvalidate()
    }

    private func receiveNext() {
        task.receive { [weak self] result in
            guard let self, case let .success(frame) = result else { return }
            let message: NovaAuthSocketMessage
            switch frame {
            case let .string(text): message = .text(text)
            case let .data(data): message = .binary(data)
            @unknown default:
                self.terminate(
                    event: .failed(NovaAuthError.transport(.cannotDecodeContentData)),
                    openingResult: nil, closeCode: .unsupportedData
                )
                return
            }
            let shouldContinue = self.lock.novaAuthLocked {
                guard let receiver = self.receiver else { return false }
                receiver.deliver(.message(message))
                return true
            }
            if shouldContinue { self.receiveNext() }
        }
    }

    private func terminate(
        event: NovaAuthSocketEvent,
        openingResult: Result<NovaAuthSocketOpening, Error>?,
        closeCode: URLSessionWebSocketTask.CloseCode? = nil
    ) {
        let (didTerminate, completion) = lock.novaAuthLocked { () -> (Bool, OpeningCompletion?) in
            guard !terminated, opening == nil || openingResult != nil else { return (false, nil) }
            terminated = true
            defer {
                opening = nil
                receiver = nil
            }
            if opening == nil {
                if let receiver { receiver.deliver(event) } else { pendingTerminalEvent = event }
            }
            return (true, opening)
        }
        guard didTerminate else { return }
        if let closeCode { task.cancel(with: closeCode, reason: nil) }
        session.finishTasksAndInvalidate()
        if let openingResult { completion?(openingResult) }
    }

    private static func transportError(_ error: Error?) -> NovaAuthError {
        .transport((error as? URLError)?.code ?? .unknown)
    }
}
