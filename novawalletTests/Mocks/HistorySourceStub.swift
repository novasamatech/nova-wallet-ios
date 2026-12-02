import XCTest
@testable import novawallet
import SubstrateSdk

/// What a stubbed history source answers to a request
enum HistorySourceAnswer {
    /// a page of history elements, each given as the JSON the source would send
    case page(nodes: [String], endCursor: String? = nil)
    case refusal(message: String, code: String? = "GRAPHQL_VALIDATION_FAILED")
    case raw(status: Int, body: String)

    /// a page without operations
    static var history: HistorySourceAnswer { .page(nodes: []) }

    var status: Int {
        switch self {
        case .page:
            200
        case .refusal:
            400
        case let .raw(status, _):
            status
        }
    }

    func createBody() throws -> Data {
        switch self {
        case let .page(nodes, endCursor):
            let cursor = endCursor.map { "\"\($0)\"" } ?? "null"
            let page = #"{"pageInfo":{"startCursor":null,"endCursor":\#(cursor)},"nodes":[\#(nodes.joined(separator: ","))]}"#

            return Data(#"{"data":{"historyElements":\#(page)}}"#.utf8)
        case let .refusal(message, code):
            var reason: [String: Any] = ["message": message]
            reason["extensions"] = code.map { ["code": $0] }

            return try JSONSerialization.data(withJSONObject: ["errors": [reason]])
        case let .raw(_, body):
            return Data(body.utf8)
        }
    }
}

/// Answers captured from a production history source on 2026-12-01 by asking it for a field it does not have
/// ("poolRewardMissing"); both came with HTTP 400. They are kept as they were received, and with the refused
/// field named the way a source without pool rewards would name it.
enum CapturedHistoryRefusal {
    static let missingField = #"{"errors":[{"message":"Cannot query field \"poolRewardMissing\" on type "# +
        #"\"HistoryElement\". Did you mean \"poolReward\"?","extensions":{"code":"GRAPHQL_VALIDATION_FAILED"}}]}"#

    static let missingFilter = #"{"errors":[{"message":"Field \"poolRewardMissing\" is not defined by type "# +
        #"\"HistoryElementFilter\". Did you mean \"poolReward\"?","# +
        #""extensions":{"code":"GRAPHQL_VALIDATION_FAILED"}}]}"#

    static let poolRewardField = #"{"errors":[{"message":"Cannot query field \"poolReward\" on type "# +
        #"\"HistoryElement\". Did you mean \"reward\"?","extensions":{"code":"GRAPHQL_VALIDATION_FAILED"}}]}"#

    static let poolRewardFilter = #"{"errors":[{"message":"Field \"poolReward\" is not defined by type "# +
        #"\"HistoryElementFilter\". Did you mean \"reward\"?","extensions":{"code":"GRAPHQL_VALIDATION_FAILED"}}]}"#

    static let poolRewardFieldWithoutSuggestion = #"{"errors":[{"message":"Cannot query field \"poolReward\" "# +
        #"on type \"HistoryElement\".","extensions":{"code":"GRAPHQL_VALIDATION_FAILED"}}]}"#

    static let poolRewardFilterWithoutSuggestion = #"{"errors":[{"message":"Field \"poolReward\" is not "# +
        #"defined by type \"HistoryElementFilter\".","extensions":{"code":"GRAPHQL_VALIDATION_FAILED"}}]}"#
}

/// A history source that keeps the queries it was asked and answers them either with prepared answers one by
/// one or by looking at the query. It serves only the host of the test chains, so it may also be registered
/// for every session of the process.
final class HistorySourceStubURLProtocol: URLProtocol {
    typealias Responder = (_ query: String) -> HistorySourceAnswer?

    static let host = ChainModelGenerator.poolsSubqueryHistoryUrl.host

    private static let mutex = NSLock()
    private static var responder: Responder?
    private static var queries: [String] = []

    static var receivedQueries: [String] {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        return queries
    }

    /// The answers are given one by one; a request beyond them fails
    static func reset(answers: [HistorySourceAnswer] = []) {
        let answersMutex = NSLock()
        var remained = answers

        reset { _ in
            answersMutex.lock()

            defer {
                answersMutex.unlock()
            }

            return remained.isEmpty ? nil : remained.removeFirst()
        }
    }

    /// The responder is called on the thread of a request and outside the lock of the stub, so it may hold
    /// its answer back until the test lets it go; requests may come at the same time
    static func reset(answering newResponder: @escaping Responder) {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        responder = newResponder
        queries = []
    }

    private static func takeAnswer(for query: String) -> HistorySourceAnswer? {
        mutex.lock()

        queries.append(query)
        let currentResponder = responder

        mutex.unlock()

        return currentResponder?(query)
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == host
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            guard let answer = try Self.takeAnswer(for: readQuery()), let url = request.url else {
                throw URLError(.badServerResponse)
            }

            let response = try XCTUnwrap(
                HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: nil)
            )

            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            try client?.urlProtocol(self, didLoad: answer.createBody())
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    // the body of a request reaches a URLProtocol as a stream only
    private func readQuery() throws -> String {
        let stream = try XCTUnwrap(request.httpBodyStream)
        stream.open()

        defer {
            stream.close()
        }

        var body = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)

        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)

            guard count > 0 else {
                break
            }

            body.append(buffer, count: count)
        }

        return try XCTUnwrap(JSONDecoder().decode(JSON.self, from: body).query?.stringValue)
    }
}
