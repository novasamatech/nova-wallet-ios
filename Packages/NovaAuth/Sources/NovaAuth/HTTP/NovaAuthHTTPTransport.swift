import Foundation
import Operation_iOS

final class NovaAuthHTTPTransport: NovaAuthHTTPProtocol {
    private let session: URLSession
    private let watchdogTimeout: TimeInterval

    init(protocolClasses: [AnyClass]? = nil, watchdogTimeout: TimeInterval = 110) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 100
        configuration.waitsForConnectivity = false
        if let protocolClasses { configuration.protocolClasses = protocolClasses }
        self.watchdogTimeout = watchdogTimeout
        session = URLSession(configuration: configuration, delegate: NovaAuthHTTPDelegate(), delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
    }

    func createResponseWrapper<T>(
        for request: URLRequest,
        kind: NovaAuthHTTPKind,
        beforeSend: @escaping () throws -> Void,
        decode: @escaping (NovaAuthResponse) throws -> T
    ) -> CompoundOperationWrapper<T> {
        let route: NovaAuthBootstrapRoute?
        do {
            route = try Self.validate(request, kind: kind)
        } catch { return .createWithError(error) }
        var frozen = request
        frozen.cachePolicy = .reloadIgnoringLocalCacheData
        frozen.httpShouldHandleCookies = false
        frozen.timeoutInterval = route?.timeout ?? 20
        let watchdog = NovaAuthHTTPWatchdog<T>(timeout: watchdogTimeout)
        let operation = NetworkOperation(
            requestFactory: BlockNetworkRequestFactory {
                try beforeSend()
                watchdog.arm()
                return frozen
            },
            resultFactory: AnyNetworkResultFactory<T> { data, response, error in
                guard watchdog.settle() else { return .failure(NovaAuthError.transport(.timedOut)) }
                return Result {
                    try decode(Self.response(to: frozen, data: data, response: response, error: error))
                }
            }
        )
        watchdog.operation = operation
        operation.networkSession = session
        return CompoundOperationWrapper(targetOperation: operation)
    }
}

private extension NovaAuthHTTPTransport {
    static func response(
        to request: URLRequest,
        data: Data?,
        response: URLResponse?,
        error: Error?
    ) throws -> NovaAuthResponse {
        if let error { throw NovaAuthError.transport((error as? URLError)?.code ?? .unknown) }
        guard let response = response as? HTTPURLResponse, response.url == request.url,
              !(300 ..< 400).contains(response.statusCode) else { throw NovaAuthError.invalidResponse }
        return NovaAuthResponse(response: response, body: data ?? Data())
    }

    static func validate(_ request: URLRequest, kind: NovaAuthHTTPKind) throws -> NovaAuthBootstrapRoute? {
        guard let url = request.url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme == "https", let host = components.host, components.user == nil,
              components.password == nil, components.fragment == nil, request.httpBodyStream == nil else {
            throw NovaAuthError.invalidRequest
        }
        let origin = "https://" + host + (components.port.map { ":\($0)" } ?? "")
        _ = try NovaAuthOrigin(origin)
        let headers = request.allHTTPHeaderFields ?? [:]
        guard !headers.keys.contains(where: NovaAuthHeaderPolicy.isRefusedByTransport) else {
            throw NovaAuthError.invalidRequest
        }
        if kind == .bootstrap { return try validateBootstrap(request, components: components) }
        guard let method = request.httpMethod.flatMap(NovaAuthMethod.init(rawValue:)),
              (kind == .businessRead && method != .post) || (kind == .businessPost && method == .post),
              let authorization = request.value(forHTTPHeaderField: HttpHeaderKey.authorization.rawValue),
              authorization.hasPrefix("Bearer ") else { throw NovaAuthError.invalidRequest }
        try NovaAuthValidation.token(String(authorization.dropFirst(7)))
        try NovaAuthRoute.validate(
            method: method,
            path: components.path,
            body: request.httpBody,
            contentType: request.value(forHTTPHeaderField: HttpHeaderKey.contentType.rawValue)
        )
        return nil
    }

    static func validateBootstrap(_ request: URLRequest, components: URLComponents) throws -> NovaAuthBootstrapRoute {
        guard request.httpMethod.flatMap(NovaAuthMethod.init(rawValue:)) == .post,
              let route = NovaAuthBootstrapRoute(rawValue: components.percentEncodedPath),
              components.percentEncodedQuery == nil, let body = request.httpBody, body.count <= route.bodyLimit,
              request.value(forHTTPHeaderField: HttpHeaderKey.authorization.rawValue) == nil,
              request.value(forHTTPHeaderField: "Content-Length") == String(body.count),
              let contentType = request.value(forHTTPHeaderField: HttpHeaderKey.contentType.rawValue)
        else { throw NovaAuthError.invalidRequest }
        try NovaAuthValidation.contentType(contentType)
        return route
    }
}

enum NovaAuthHeaderPolicy {
    private static let refusedNames: Set<String> = [
        "cookie",
        "cookie2",
        "transfer-encoding",
        "te",
        "trailer",
        "content-encoding",
        "proxy-authorization",
        "x-challenge",
        "x-signature"
    ]

    private static let refusedPrefixes = ["x-client-", "x-attestation", "x-app-attest"]

    private static let packageNames: Set<String> = ["authorization", "content-type", "content-length", "host"]

    private static let tokenSymbols = Set("!#$%&'*+-.^_`|~".utf8)

    static func isRefusedByTransport(_ name: String) -> Bool {
        let key = name.lowercased()
        return refusedNames.contains(key) || refusedPrefixes.contains(where: key.hasPrefix)
    }

    static func validate(extra headers: [String: String]) throws {
        guard Set(headers.keys.map { $0.lowercased() }).count == headers.count else {
            throw NovaAuthError.invalidRequest
        }

        for (name, value) in headers {
            guard !name.isEmpty, name.utf8.allSatisfy(isTokenCharacter),
                  !packageNames.contains(name.lowercased()), !isRefusedByTransport(name),
                  value.utf8.allSatisfy({ (32 ... 126).contains($0) }) else {
                throw NovaAuthError.invalidRequest
            }
        }
    }

    private static func isTokenCharacter(_ byte: UInt8) -> Bool {
        (48 ... 57).contains(byte) || (65 ... 90).contains(byte) || (97 ... 122).contains(byte) ||
            tokenSymbols.contains(byte)
    }
}
