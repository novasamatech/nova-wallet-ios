import XCTest
@testable import novawallet
import Operation_iOS
import SubstrateSdk

final class AssetHistoryFacadePoolRewardsTests: XCTestCase {
    private let poolRewardField = "poolReward"
    private let poolRewardFilter = "poolReward: { isNull: false }"
    private let rewardFilter = "reward: { isNull: false }"

    override func tearDown() {
        HistorySourceStubURLProtocol.reset()

        super.tearDown()
    }

    // MARK: Condition

    func testPoolRewardsAreRequestedByRuntimeWithoutStakingConfig() throws {
        let chain = ChainModelGenerator.generatePoolsChain(nativeStakings: nil)

        let query = try fetchQuery(for: chain.nativePoolsChainAsset, runtime: .ready(.withPools), filter: .all)

        // once as a condition of the request and once as a field of the answer
        XCTAssertTrue(query.contains(poolRewardFilter))
        XCTAssertEqual(query.components(separatedBy: poolRewardField).count - 1, 2)
    }

    func testRewardsFilterIncludesPoolRewardsByRuntime() throws {
        let chain = ChainModelGenerator.generatePoolsChain(nativeStakings: nil)

        let query = try fetchQuery(
            for: chain.nativePoolsChainAsset,
            runtime: .ready(.withPools),
            filter: .rewardsAndSlashes
        )

        XCTAssertTrue(query.contains(poolRewardFilter))
        XCTAssertTrue(query.contains(rewardFilter))
    }

    func testPoolRewardsAreNotRequestedWithoutPalletWhateverConfigSays() throws {
        let chain = ChainModelGenerator.generatePoolsChain(nativeStakings: [.relaychain, .nominationPools])

        let query = try fetchQuery(for: chain.nativePoolsChainAsset, runtime: .ready(.withoutPools), filter: .all)

        XCTAssertFalse(query.contains(poolRewardField))
        XCTAssertTrue(query.contains(rewardFilter))
    }

    func testRuntimeIsNotRequestedForOtherTokens() throws {
        let chain = ChainModelGenerator.generatePoolsChain(secondaryStakings: [.nominationPools])

        let query = try fetchQuery(for: chain.secondaryPoolsChainAsset, runtime: nil, filter: .all)

        XCTAssertFalse(query.contains(poolRewardField))
    }

    func testRuntimeIsNotRequestedForLightSyncChain() throws {
        let chain = ChainModelGenerator.generatePoolsChain(nativeStakings: [.nominationPools], syncMode: .light)

        let query = try fetchQuery(for: chain.nativePoolsChainAsset, runtime: nil, filter: .all)

        XCTAssertFalse(query.contains(poolRewardField))
    }

    // the sync mode is read from the registry, not from the chain the history was opened with
    func testPoolRewardsAreRequestedOnceChainOfOpenHistoryIsInFullSync() throws {
        let openedWith = ChainModelGenerator.generatePoolsChain(syncMode: .light)

        let query = try fetchQuery(
            for: openedWith.nativePoolsChainAsset,
            runtime: .ready(.withPools),
            filter: .all,
            currentChain: openedWith.updatingSyncMode(for: .full)
        )

        XCTAssertTrue(query.contains(poolRewardFilter))
    }

    // MARK: History never waits for the runtime and never fails because of it

    func testHistoryIsRequestedWithoutPoolRewardsWhileRuntimeIsNotBuilt() throws {
        let chain = ChainModelGenerator.generatePoolsChain(nativeStakings: [.nominationPools])

        let query = try fetchQuery(for: chain.nativePoolsChainAsset, runtime: .notBuilt, filter: .all)

        XCTAssertFalse(query.contains(poolRewardField))
        XCTAssertTrue(query.contains(rewardFilter))
    }

    func testHistoryIsRequestedWithoutPoolRewardsWhenRegistryHasNoRuntime() throws {
        let chain = ChainModelGenerator.generatePoolsChain(nativeStakings: [.nominationPools])

        let query = try fetchQuery(for: chain.nativePoolsChainAsset, runtime: .missing, filter: .all)

        XCTAssertFalse(query.contains(poolRewardField))
        XCTAssertTrue(query.contains(rewardFilter))
    }

    func testHistoryIsRequestedWithoutPoolRewardsWhenRuntimeRequestFails() throws {
        let chain = ChainModelGenerator.generatePoolsChain(nativeStakings: [.nominationPools])

        let query = try fetchQuery(for: chain.nativePoolsChainAsset, runtime: .failing, filter: .all)

        XCTAssertFalse(query.contains(poolRewardField))
        XCTAssertTrue(query.contains(rewardFilter))
    }

    // MARK: History source without pool rewards in its schema

    // The answers below have the shape captured from a production history source on 2026-12-01 by asking it
    // for a field it does not have ("poolRewardMissing"); both came with HTTP 400. `CapturedRefusal` keeps
    // them as they were received, and with the refused field named the way a source without pool rewards
    // would name it.

    func testRefusedFieldIsAnsweredWithOneRequestWithoutPoolRewards() throws {
        for body in [CapturedRefusal.poolRewardField, CapturedRefusal.poolRewardFieldWithoutSuggestion] {
            let fetch = try fetchHistory(answers: [.raw(status: 400, body: body), .history])

            XCTAssertNoThrow(try fetch.result.get(), body)
            XCTAssertEqual(fetch.queries.map { $0.contains(poolRewardField) }, [true, false], body)
        }
    }

    func testRefusedFilterIsAnsweredWithOneRequestWithoutPoolRewards() throws {
        for body in [CapturedRefusal.poolRewardFilter, CapturedRefusal.poolRewardFilterWithoutSuggestion] {
            let fetch = try fetchHistory(answers: [.raw(status: 400, body: body), .history])

            XCTAssertNoThrow(try fetch.result.get(), body)
            XCTAssertEqual(fetch.queries.map { $0.contains(poolRewardField) }, [true, false], body)
        }
    }

    func testRefusalIsAnsweredOnlyOnce() throws {
        let refusal = HistorySourceAnswer.refusal(
            message: "Cannot query field \"poolReward\" on type \"HistoryElement\"."
        )

        let fetch = try fetchHistory(answers: [refusal, refusal, .history])

        XCTAssertThrowsError(try fetch.result.get())
        XCTAssertEqual(fetch.queries.count, 2)
    }

    func testAcceptedRequestIsNotRepeated() throws {
        let fetch = try fetchHistory(answers: [.history, .history])

        XCTAssertNoThrow(try fetch.result.get())
        XCTAssertEqual(fetch.queries.map { $0.contains(poolRewardField) }, [true])
    }

    func testOtherFailuresAreNotRepeated() throws {
        let otherFailures: [HistorySourceAnswer] = [
            // the captured answers as they were received: another field is refused, pool rewards are only
            // suggested
            .raw(status: 400, body: CapturedRefusal.missingField),
            .raw(status: 400, body: CapturedRefusal.missingFilter),
            .refusal(message: "Cannot query field \"swap\" on type \"HistoryElement\"."),
            .refusal(
                message: "Syntax Error: Expected Name, found \"poolReward\".",
                code: "GRAPHQL_PARSE_FAILED"
            ),
            .refusal(message: "Cannot query field \"poolReward\" on type \"HistoryElement\".", code: nil),
            .raw(status: 400, body: "poolReward"),
            .raw(status: 500, body: "{}")
        ]

        for failure in otherFailures {
            let fetch = try fetchHistory(answers: [failure, .history])

            XCTAssertThrowsError(try fetch.result.get(), "\(failure)")
            XCTAssertEqual(fetch.queries.count, 1, "\(failure)")
        }
    }
}

private extension AssetHistoryFacadePoolRewardsTests {
    struct Fetch {
        let result: Result<WalletRemoteHistoryData, Error>
        let queries: [String]
    }

    /// The query of the single request the history sends when its source accepts it
    func fetchQuery(
        for chainAsset: ChainAsset,
        runtime: PoolsRuntimeState?,
        filter: WalletHistoryFilter,
        currentChain: ChainModel? = nil
    ) throws -> String {
        let fetch = try fetchHistory(
            for: chainAsset,
            runtime: runtime,
            filter: filter,
            answers: [.history],
            currentChain: currentChain
        )

        _ = try fetch.result.get()

        XCTAssertEqual(fetch.queries.count, 1)

        return try XCTUnwrap(fetch.queries.first)
    }

    /// One page request of a native token on a chain with pools, against a history source that gives the
    /// answers one by one
    func fetchHistory(answers: [HistorySourceAnswer]) throws -> Fetch {
        try fetchHistory(
            for: ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset,
            runtime: .ready(.withPools),
            filter: .all,
            answers: answers
        )
    }

    func fetchHistory(
        for chainAsset: ChainAsset,
        runtime: PoolsRuntimeState?,
        filter: WalletHistoryFilter,
        answers: [HistorySourceAnswer],
        currentChain: ChainModel? = nil
    ) throws -> Fetch {
        HistorySourceStubURLProtocol.reset(answers: answers)

        // the chain as the registry has it now; the registry is not asked about the chain of a token that
        // is not native
        let knownChain = chainAsset.asset.isUtility ? currentChain ?? chainAsset.chain : nil

        let facade = try AssetHistoryFacade(
            poolsRuntimeFactory: PoolsRuntimeOperationFactory(
                chainRegistry: MockChainRegistryProtocol().applyingPools(chain: knownChain, runtime: runtime),
                logger: Logger.shared
            )
        )

        let factory = try XCTUnwrap(facade.createOperationFactory(for: chainAsset, filter: filter))

        let wrapper = factory.createOperationWrapper(
            for: AccountId.random(of: 32)!,
            pagination: Pagination(count: 10)
        )

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HistorySourceStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        wrapper.allOperations
            .compactMap { $0 as? NetworkOperation<SubqueryHistoryData> }
            .forEach { $0.networkSession = session }

        OperationQueue().addOperations(wrapper.allOperations, waitUntilFinished: true)

        let result = try XCTUnwrap(wrapper.targetOperation.result)

        return Fetch(result: result, queries: HistorySourceStubURLProtocol.receivedQueries)
    }
}

private enum HistorySourceAnswer {
    case history
    case refusal(message: String, code: String? = "GRAPHQL_VALIDATION_FAILED")
    case raw(status: Int, body: String)

    var status: Int {
        switch self {
        case .history:
            200
        case .refusal:
            400
        case let .raw(status, _):
            status
        }
    }

    func createBody() throws -> Data {
        switch self {
        case .history:
            let emptyPage = #"{"pageInfo":{"startCursor":null,"endCursor":null},"nodes":[]}"#

            return Data(#"{"data":{"historyElements":\#(emptyPage)}}"#.utf8)
        case let .refusal(message, code):
            var reason: [String: Any] = ["message": message]
            reason["extensions"] = code.map { ["code": $0] }

            return try JSONSerialization.data(withJSONObject: ["errors": [reason]])
        case let .raw(_, body):
            return Data(body.utf8)
        }
    }
}

private enum CapturedRefusal {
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

/// A history source that gives the prepared answers one by one and keeps the queries it was asked
private final class HistorySourceStubURLProtocol: URLProtocol {
    private static let mutex = NSLock()
    private static var answers: [HistorySourceAnswer] = []
    private static var queries: [String] = []

    static var receivedQueries: [String] {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        return queries
    }

    static func reset(answers newAnswers: [HistorySourceAnswer] = []) {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        answers = newAnswers
        queries = []
    }

    private static func takeAnswer(for query: String) -> HistorySourceAnswer? {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        queries.append(query)

        return answers.isEmpty ? nil : answers.removeFirst()
    }

    override class func canInit(with _: URLRequest) -> Bool { true }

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
