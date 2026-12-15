import Foundation
import CoreFoundation
import NovaAuth
import Operation_iOS

enum EvmRpcProxyChains {
    static let pathByChainId: [ChainModel.Id: String] = [KnowChainId.ethereum: "/v1/erpc/evm/1"]
}

final class EvmRpcProxyURLProtocol: URLProtocol {
    private struct Configuration {
        let endpoint: NovaAuthEndpoint
        let operationQueue: OperationQueue
    }

    private enum State {
        case idle, loading, finishing, stopped
    }

    private enum Constants {
        static let bodyLimit = 256 * 1024
        static let defaultTimeout: TimeInterval = 15
        static let omittedHeaders: Set<String> = [
            "content-encoding", "content-length", "transfer-encoding", "set-cookie"
        ]
    }

    private static let installationLock = NSLock()
    private static var installedConfiguration: Configuration?

    private let stateLock = NSLock()
    private let callStore = CancellableCallStore()
    private var state: State = .idle
    private var deadline: DispatchWorkItem?

    static func install(endpoint: NovaAuthEndpoint?, operationQueue: OperationQueue) {
        installationLock.withLock {
            if let endpoint {
                if installedConfiguration == nil {
                    URLProtocol.registerClass(Self.self)
                }
                installedConfiguration = Configuration(endpoint: endpoint, operationQueue: operationQueue)
            } else {
                installedConfiguration = nil
                URLProtocol.unregisterClass(Self.self)
            }
        }
    }

    override static func canInit(with request: URLRequest) -> Bool {
        guard let configuration = configuration else { return false }
        return matchingComponents(for: request, in: configuration) != nil
    }

    override static func canInit(with task: URLSessionTask) -> Bool {
        guard task is URLSessionDataTask, let request = task.currentRequest ?? task.originalRequest else {
            return false
        }
        return canInit(with: request)
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let runLoop: CFRunLoop = CFRunLoopGetCurrent()
        let timeout = request.timeoutInterval
        let expiry = DispatchTime.now() + (timeout > 0 ? timeout : Constants.defaultTimeout)
        let deadline = DispatchWorkItem { [weak self] in
            self?.finish(.failure(URLError(.timedOut)), on: runLoop, cancellingCall: true)
        }

        let started = stateLock.withLock {
            guard state == .idle else { return false }
            state = .loading
            self.deadline = deadline
            return true
        }
        guard started else { return }

        DispatchQueue.global().asyncAfter(deadline: expiry, execute: deadline)

        guard let configuration = Self.configuration,
              let components = Self.matchingComponents(for: request, in: configuration) else {
            finish(.failure(URLError(.cannotConnectToHost)), on: runLoop)
            return
        }

        configuration.operationQueue.addOperation { [weak self] in
            self?.load(path: components.percentEncodedPath, using: configuration, on: runLoop)
        }
    }

    override func stopLoading() {
        let work = stateLock.withLock {
            state = .stopped
            return detachWork()
        }
        work.deadline?.cancel()
        work.call?.cancel()
    }
}

private extension EvmRpcProxyURLProtocol {
    private static var configuration: Configuration? {
        installationLock.withLock { installedConfiguration }
    }

    private static func matchingComponents(for request: URLRequest, in configuration: Configuration) -> URLComponents? {
        let origin = configuration.endpoint.context.origin.url
        guard request.httpMethod?.caseInsensitiveCompare(HttpMethod.post.rawValue) == .orderedSame,
              request.value(forHTTPHeaderField: HttpHeaderKey.authorization.rawValue) == nil,
              let url = request.url,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: true),
              components.scheme == "https",
              components.host?.lowercased() == origin.host?.lowercased(),
              components.port == origin.port,
              components.user == nil,
              components.password == nil,
              components.percentEncodedQuery == nil,
              components.percentEncodedFragment == nil,
              EvmRpcProxyChains.pathByChainId.values.contains(components.percentEncodedPath) else {
            return nil
        }
        return components
    }

    var isLoading: Bool {
        stateLock.withLock { state == .loading }
    }

    private func load(path: String, using configuration: Configuration, on runLoop: CFRunLoop) {
        guard isLoading else { return }
        let body: Data?
        do {
            body = try readBody()
        } catch {
            finish(.failure(error), on: runLoop)
            return
        }

        guard isLoading else { return }
        do {
            let authRequest = try NovaAuthRequest(
                context: configuration.endpoint.context,
                method: .post,
                path: path,
                queryItems: [],
                body: body,
                contentType: request.value(forHTTPHeaderField: HttpHeaderKey.contentType.rawValue)
                    ?? HttpContentType.json.rawValue,
                intent: .background
            )

            let wrapper = configuration.endpoint.client.createResponseWrapper(for: authRequest) { [weak self] in
                guard self?.isLoading == true else { throw NovaAuthError.cancelled }
            }
            enqueue(wrapper, in: configuration.operationQueue, on: runLoop)
        } catch {
            finish(.failure(URLError(.cannotConnectToHost)), on: runLoop)
        }
    }

    func readBody() throws -> Data? {
        if let body = request.httpBody {
            guard body.count <= Constants.bodyLimit else { throw URLError(.dataLengthExceedsMaximum) }
            return body
        }
        guard let stream = request.httpBodyStream else { return nil }

        stream.open()
        defer { stream.close() }

        var body = Data()
        var buffer = [UInt8](repeating: 0, count: 8 * 1024)
        while isLoading {
            let remaining = Constants.bodyLimit - body.count
            let count = stream.read(&buffer, maxLength: min(buffer.count, remaining + 1))
            guard count >= 0 else { throw stream.streamError ?? URLError(.cannotConnectToHost) }
            guard count > 0 else { return body }
            guard count <= remaining else { throw URLError(.dataLengthExceedsMaximum) }
            body.append(contentsOf: buffer.prefix(count))
        }
        throw NovaAuthError.cancelled
    }

    func enqueue(
        _ wrapper: CompoundOperationWrapper<NovaAuthResponse>,
        in queue: OperationQueue,
        on runLoop: CFRunLoop
    ) {
        let target = wrapper.targetOperation
        target.completionBlock = { [weak self, weak target] in
            guard let target else { return }
            self?.finish(Result { try target.extractNoCancellableResultData() }, on: runLoop)
        }

        let accepted = stateLock.withLock {
            guard state == .loading else { return false }
            // Cancelling a NovaAuth waiter can finish it synchronously, before Foundation accepts it.
            callStore.store(call: wrapper)
            queue.addOperations(wrapper.allOperations, waitUntilFinished: false)
            return true
        }
        if !accepted {
            wrapper.cancel()
        }
    }

    func detachWork() -> (call: OperatingCall?, deadline: DispatchWorkItem?) {
        let work = (callStore.operatingCall, deadline)
        callStore.clear()
        deadline = nil
        return work
    }

    func finish(_ result: Result<NovaAuthResponse, Error>, on runLoop: CFRunLoop, cancellingCall: Bool = false) {
        let work = stateLock.withLock { () -> (call: OperatingCall?, deadline: DispatchWorkItem?)? in
            guard state == .loading else { return nil }
            state = .finishing
            return detachWork()
        }
        guard let work else { return }
        work.deadline?.cancel()
        if cancellingCall {
            work.call?.cancel()
        }

        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) { [weak self] in
            self?.deliver(result)
        }
        CFRunLoopWakeUp(runLoop)
    }

    func deliver(_ result: Result<NovaAuthResponse, Error>) {
        guard let client, canDeliver else { return }

        switch result {
        case let .success(reply):
            guard let response = makeResponse(from: reply.response) else {
                client.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
                return
            }
            guard canDeliver else { return }
            client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)

            if !reply.body.isEmpty, canDeliver {
                client.urlProtocol(self, didLoad: reply.body)
            }
            if canDeliver {
                client.urlProtocolDidFinishLoading(self)
            }
        case let .failure(error):
            client.urlProtocol(self, didFailWithError: urlError(from: error))
        }
    }

    var canDeliver: Bool {
        stateLock.withLock { state == .finishing }
    }

    func makeResponse(from original: HTTPURLResponse) -> HTTPURLResponse? {
        guard let url = request.url else { return nil }
        var headers: [String: String] = [:]
        for (key, value) in original.allHeaderFields {
            guard let name = key as? String, !Constants.omittedHeaders.contains(name.lowercased()) else { continue }
            headers[name] = String(describing: value)
        }
        return HTTPURLResponse(
            url: url,
            statusCode: original.statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        )
    }

    func urlError(from error: Error) -> URLError {
        let code: URLError.Code?
        if case let .transport(transportCode) = error as? NovaAuthError {
            code = transportCode
        } else {
            code = (error as? URLError)?.code
        }

        // Operation-iOS never completes a NetworkOperation on a cancelled URL error.
        guard let code, code != .cancelled else { return URLError(.cannotConnectToHost) }
        return URLError(code)
    }
}
