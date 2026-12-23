import Foundation
import Operation_iOS

protocol NovaAuthCredentialAuthority: AnyObject {
    var http: NovaAuthHTTPProtocol { get }
    var socket: NovaAuthSocketTransportProtocol { get }
    var requestQueue: OperationQueue { get }
    func demand(
        context: NovaAuthContext,
        expectedClientID: String?,
        intent: NovaAuthDemandIntent,
        cancellation: NovaAuthCancellation,
        completion: @escaping (Result<NovaAuthTokenRecord, Error>) -> Void
    )
    func checkSend(request: NovaAuthRequest, record: NovaAuthTokenRecord) throws
    func receive(_ result: Result<NovaAuthResponse, Error>, request: NovaAuthRequest) throws
    func reject(record: NovaAuthTokenRecord, repeated: Bool, requestID: String?) throws
}

final class NovaAuthAuthorizedOperationFactory {
    private let owner: NovaAuthCredentialAuthority

    init(owner: NovaAuthCredentialAuthority) {
        self.owner = owner
    }

    func createWrapper(
        request: NovaAuthRequest,
        beforeSend: @escaping () throws -> Void
    ) -> CompoundOperationWrapper<NovaAuthResponse> {
        createWrapper(
            request: request, beforeSend: beforeSend, isUpgrade: false,
            send: { [owner] request, beforeSend in
                owner.http.createResponseWrapper(for: request, kind: .authorized, beforeSend: beforeSend, decode: { $0 })
            },
            response: { $0 }
        )
    }

    func createSocketWrapper(request: NovaAuthRequest) -> CompoundOperationWrapper<NovaAuthSocketOpening> {
        createWrapper(
            request: request, beforeSend: {}, isUpgrade: true,
            send: { [owner] request, beforeSend in
                owner.socket.createOpenWrapper(for: request, beforeSend: beforeSend)
            },
            response: { opening in
                guard case let .refused(response) = opening else { return nil }
                return response
            }
        )
    }

    private func createWrapper<Value>(
        request: NovaAuthRequest,
        beforeSend: @escaping () throws -> Void,
        isUpgrade: Bool,
        send: @escaping (URLRequest, @escaping () throws -> Void) -> CompoundOperationWrapper<Value>,
        response: @escaping (Value) -> NovaAuthResponse?
    ) -> CompoundOperationWrapper<Value> {
        let operation = NovaAuthWaiterOperation<Value> { [owner] cancellation, completion in
            let exchange = NovaAuthExchange(
                owner: owner,
                request: request,
                cancellation: cancellation,
                beforeSend: beforeSend,
                completion: completion,
                isUpgrade: isUpgrade,
                send: send,
                response: response
            )
            exchange.admit(repeated: false)
        }
        return CompoundOperationWrapper(targetOperation: operation)
    }
}

private final class NovaAuthExchange<Value> {
    let owner: NovaAuthCredentialAuthority
    let request: NovaAuthRequest
    let cancellation: NovaAuthCancellation
    let beforeSend: () throws -> Void
    let completion: (Result<Value, Error>) -> Void
    let isUpgrade: Bool
    let send: (URLRequest, @escaping () throws -> Void) -> CompoundOperationWrapper<Value>
    let response: (Value) -> NovaAuthResponse?
    private var readmitted = false
    private var clientID: String?

    init(
        owner: NovaAuthCredentialAuthority,
        request: NovaAuthRequest,
        cancellation: NovaAuthCancellation,
        beforeSend: @escaping () throws -> Void,
        completion: @escaping (Result<Value, Error>) -> Void,
        isUpgrade: Bool,
        send: @escaping (URLRequest, @escaping () throws -> Void) -> CompoundOperationWrapper<Value>,
        response: @escaping (Value) -> NovaAuthResponse?
    ) {
        self.owner = owner
        self.request = request
        self.cancellation = cancellation
        self.beforeSend = beforeSend
        self.completion = completion
        self.isUpgrade = isUpgrade
        self.send = send
        self.response = response
    }

    func admit(repeated: Bool) {
        owner.demand(
            context: request.context, expectedClientID: clientID, intent: request.intent, cancellation: cancellation
        ) { [self] result in
            do {
                try cancellation.check()
                let record = try result.get()
                clientID = record.clientID
                try sendRequest(record: record, repeated: repeated)
            } catch { finish(.failure(NovaAuth.safeError(error))) }
        }
    }

    private func sendRequest(record: NovaAuthTokenRecord, repeated: Bool) throws {
        var urlRequest = try URLRequest(url: request.makeURL())
        urlRequest.httpMethod = request.method.rawValue
        urlRequest.httpBody = request.body
        request.headers.forEach { urlRequest.setValue($0.value, forHTTPHeaderField: $0.key) }
        urlRequest.setValue("Bearer " + record.accessToken, forHTTPHeaderField: HttpHeaderKey.authorization.rawValue)
        if let type = request.contentType {
            urlRequest.setValue(type, forHTTPHeaderField: HttpHeaderKey.contentType.rawValue)
        }
        if let body = request.body { urlRequest.setValue(String(body.count), forHTTPHeaderField: "Content-Length") }
        let wrapper = send(urlRequest) { [self] in
            try cancellation.check()
            try checkCredential(record)
            do {
                try beforeSend()
            } catch {
                throw NovaAuthCallerAbort(underlying: error)
            }
            try cancellation.check()
            try checkCredential(record)
        }
        let target = wrapper.targetOperation
        target.completionBlock = { [self, weak target] in
            let result = target?.result ?? .failure(NovaAuthError.cancelled)
            target?.completionBlock = nil
            didSend(result, record: record, repeated: repeated)
        }
        try cancellation.enqueue(wrapper, on: owner.requestQueue)
    }

    private func didSend(_ result: Result<Value, Error>, record: NovaAuthTokenRecord, repeated: Bool) {
        do {
            try cancellation.check()
            if case let .failure(error) = result {
                if let abort = error as? NovaAuthCallerAbort {
                    finish(.failure(abort.underlying))
                    return
                }
                if error is NovaAuthUnsentCredential {
                    guard !readmitted else { throw NovaAuthError.credentialUnavailable }
                    readmitted = true
                    admit(repeated: repeated)
                    return
                }
            }
            if !isUpgrade {
                let authorizedResult: Result<NovaAuthResponse, Error> = result.flatMap { value in
                    response(value).map(Result.success) ?? .failure(NovaAuthError.invalidResponse)
                }
                try owner.receive(authorizedResult, request: request)
            }
            let value = try result.get()
            if let response = response(value),
               NovaAuthBearerDenial.isInvalidToken(response, request: request, bodyless: isUpgrade) {
                let requestID = NovaAuthWire.requestID(response.response)
                try owner.reject(record: record, repeated: repeated, requestID: requestID)
                if repeated { throw NovaAuthError.authorizationDenied(requestID: requestID) }
                admit(repeated: true)
            } else {
                finish(.success(value))
            }
        } catch { finish(.failure(NovaAuth.safeError(error))) }
    }

    private func checkCredential(_ record: NovaAuthTokenRecord) throws {
        do {
            try owner.checkSend(request: request, record: record)
        } catch NovaAuthError.credentialUnavailable {
            throw NovaAuthUnsentCredential()
        }
    }

    func finish(_ result: Result<Value, Error>) {
        cancellation.release()
        if !cancellation.isCancelled { completion(result) }
    }
}

private struct NovaAuthCallerAbort: Error {
    let underlying: Error
}

private struct NovaAuthUnsentCredential: Error {}
