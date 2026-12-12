import Foundation
import Operation_iOS

public enum NovaAuthMethod: String { case get = "GET", head = "HEAD", post = "POST" }
public enum NovaAuthDemandIntent { case userDriven, background }

public struct NovaAuthRequest {
    public let context: NovaAuthContext
    public let method: NovaAuthMethod
    public let path: String
    public let queryItems: [URLQueryItem]
    public let body: Data?
    public let contentType: String?
    public let intent: NovaAuthDemandIntent
    public let headers: [String: String]

    public init(
        context: NovaAuthContext,
        method: NovaAuthMethod,
        path: String,
        queryItems: [URLQueryItem],
        body: Data?,
        contentType: String?,
        intent: NovaAuthDemandIntent = .userDriven,
        headers: [String: String] = [:]
    ) throws {
        try NovaAuthRoute.validate(method: method, path: path, body: body, contentType: contentType)
        try NovaAuthHeaderPolicy.validate(extra: headers)
        self.context = context
        self.method = method
        self.path = path
        self.queryItems = queryItems
        self.body = body
        self.contentType = contentType
        self.intent = intent
        self.headers = headers
        _ = try makeURL()
    }

    func makeURL() throws -> URL {
        guard var components = URLComponents(string: context.origin.value) else { throw NovaAuthError.invalidRequest }
        components.path = path
        components.queryItems = queryItems.isEmpty ? nil : queryItems
        guard let url = components.url, components.fragment == nil,
              url.absoluteString.utf8.count <= 2048,
              url.scheme == "https", url.host == context.origin.url.host,
              url.port == context.origin.url.port, url.path == path else { throw NovaAuthError.invalidRequest }
        return url
    }
}

public struct NovaAuthResponse {
    public let response: HTTPURLResponse
    public let body: Data

    public init(response: HTTPURLResponse, body: Data) {
        self.response = response
        self.body = body
    }

    public var requestID: String? { NovaAuthWire.requestID(response) }
    public var serverError: NovaAuthServerError { NovaAuthWire.serverError(self) }
    public var isGatewayRequestDefect: Bool { NovaAuthWire.isGatewayRequestDefect(self) }
}

public protocol NovaAuthClientProtocol: AnyObject {
    var isSupported: Bool { get }
    func createAdmissionWrapper(
        in context: NovaAuthContext
    ) -> CompoundOperationWrapper<Void>
    func createResponseWrapper(
        for request: NovaAuthRequest,
        beforeSend: @escaping () throws -> Void
    ) -> CompoundOperationWrapper<NovaAuthResponse>
}
