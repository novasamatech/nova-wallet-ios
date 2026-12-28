import Foundation

/// Installed only on the test sessions. Unexpected requests fail without reaching the network.
final class ConfigMirrorStubURLProtocol: URLProtocol {
    enum Response {
        case response(Int, Data)
        case failure(URLError.Code)
    }

    private static let mutex = NSLock()
    private static var responses: [URL: Response] = [:]
    private static var recorded: [URLRequest] = []

    static var requests: [URLRequest] {
        mutex.lock()
        defer { mutex.unlock() }

        return recorded
    }

    static var configuration: URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ConfigMirrorStubURLProtocol.self]
        return config
    }

    static func stub(_ stubs: [URL: Response]) {
        mutex.lock()
        responses = stubs
        recorded = []
        mutex.unlock()
    }

    override class func canInit(with _: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }

        Self.mutex.lock()
        Self.recorded.append(request)
        let stub = Self.responses[url]
        Self.mutex.unlock()

        switch stub {
        case let .response(status, data):
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        case let .failure(code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case nil:
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
        }
    }

    override func stopLoading() {}
}
