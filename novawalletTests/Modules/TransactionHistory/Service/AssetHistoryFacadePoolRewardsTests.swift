import XCTest
@testable import novawallet
import Operation_iOS
import SubstrateSdk

final class AssetHistoryFacadePoolRewardsTests: XCTestCase {
    private let poolRewardField = HistorySourceNode.poolRewardField
    private let poolRewardFilter = HistorySourceNode.poolRewardsCondition
    private let rewardFilter = HistorySourceNode.rewardsCondition

    override func tearDown() {
        HistorySourceStubURLProtocol.reset()

        super.tearDown()
    }

    // MARK: What is requested

    // Whether a network has pools is decided by the open history (`TransactionHistoryPoolOperationsTests`);
    // the requests only follow that decision

    func testPoolRewardsAreRequestedWhenHistoryAsksForThem() throws {
        let query = try fetchQuery(requestingPoolRewards: true, filter: .all)

        // once as a condition of the request and once as a field of the answer
        XCTAssertTrue(query.contains(poolRewardFilter))
        XCTAssertEqual(query.components(separatedBy: poolRewardField).count - 1, 2)
    }

    func testRewardsFilterIncludesPoolRewards() throws {
        let query = try fetchQuery(requestingPoolRewards: true, filter: .rewardsAndSlashes)

        XCTAssertTrue(query.contains(poolRewardFilter))
        XCTAssertTrue(query.contains(rewardFilter))
    }

    func testPoolRewardsAreNotRequestedWhenHistoryDoesNotAskForThem() throws {
        let query = try fetchQuery(requestingPoolRewards: false, filter: .all)

        XCTAssertFalse(query.contains(poolRewardField))
        XCTAssertTrue(query.contains(rewardFilter))
    }

    func testRequestWithoutPoolRewardsIsFinalWhateverSourceAnswers() throws {
        let policy = PoolRewardsPolicySpy(requestsPoolRewards: false)

        let fetch = try fetchHistory(
            policy: policy,
            answers: [.raw(status: 400, body: CapturedHistoryRefusal.poolRewardField), .history]
        )

        XCTAssertThrowsError(try fetch.result.get())
        XCTAssertEqual(fetch.queries.count, 1)
        XCTAssertEqual(policy.refusals, 0)
    }

    // MARK: History source without pool rewards in its schema

    // `CapturedHistoryRefusal` keeps the answers of a production source as they were received

    func testRefusedFieldIsAnsweredWithOneRequestWithoutPoolRewards() throws {
        for body in [CapturedHistoryRefusal.poolRewardField, CapturedHistoryRefusal.poolRewardFieldWithoutSuggestion] {
            let fetch = try fetchHistory(answers: [.raw(status: 400, body: body), .history])

            XCTAssertNoThrow(try fetch.result.get(), body)
            XCTAssertEqual(fetch.queries.map { $0.contains(poolRewardField) }, [true, false], body)
        }
    }

    func testRefusedFilterIsAnsweredWithOneRequestWithoutPoolRewards() throws {
        for body in [CapturedHistoryRefusal.poolRewardFilter, CapturedHistoryRefusal.poolRewardFilterWithoutSuggestion] {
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

    func testRefusalIsReportedSoThatSourceIsNotAskedAgain() throws {
        // given
        let logger = RecordingLogger()
        let chainName = "Pools chain"
        let mode = PoolOperationsHistoryMode(chainName: chainName, logger: logger)
        XCTAssertTrue(mode.apply(networkHasPools: true))

        let refusal = HistorySourceAnswer.raw(status: 400, body: CapturedHistoryRefusal.poolRewardFilter)

        // when
        let refused = try fetchHistory(policy: mode, answers: [refusal, .history])
        let nextPage = try fetchHistory(policy: mode, answers: [.history])
        let anotherRefusal = try fetchHistory(policy: mode, answers: [refusal])

        // then
        XCTAssertNoThrow(try refused.result.get())
        XCTAssertEqual(refused.queries.map { $0.contains(poolRewardField) }, [true, false])

        XCTAssertNoThrow(try nextPage.result.get())
        XCTAssertEqual(nextPage.queries.map { $0.contains(poolRewardField) }, [false])

        // a request without pool rewards has nothing to be answered with a refusal of them
        XCTAssertThrowsError(try anotherRefusal.result.get())

        XCTAssertFalse(mode.hidesPoolTransfers)
        XCTAssertEqual(logger.warnings.count, 1)
        XCTAssertEqual(logger.warnings.first?.contains(chainName), true)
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
            .raw(status: 400, body: CapturedHistoryRefusal.missingField),
            .raw(status: 400, body: CapturedHistoryRefusal.missingFilter),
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
            let policy = PoolRewardsPolicySpy(requestsPoolRewards: true)
            let fetch = try fetchHistory(policy: policy, answers: [failure, .history])

            XCTAssertThrowsError(try fetch.result.get(), "\(failure)")
            XCTAssertEqual(fetch.queries.count, 1, "\(failure)")
            XCTAssertEqual(policy.refusals, 0, "\(failure)")
        }
    }
}

private extension AssetHistoryFacadePoolRewardsTests {
    struct Fetch {
        let result: Result<WalletRemoteHistoryData, Error>
        let queries: [String]
    }

    /// The query of the single request the history sends when its source accepts it
    func fetchQuery(requestingPoolRewards: Bool, filter: WalletHistoryFilter) throws -> String {
        let fetch = try fetchHistory(
            policy: PoolRewardsPolicySpy(requestsPoolRewards: requestingPoolRewards),
            filter: filter,
            answers: [.history]
        )

        _ = try fetch.result.get()

        XCTAssertEqual(fetch.queries.count, 1)

        return try XCTUnwrap(fetch.queries.first)
    }

    /// One page request of a native token, against a history source that gives the answers one by one
    func fetchHistory(
        policy: SubqueryPoolRewardsPolicyProtocol = PoolRewardsPolicySpy(requestsPoolRewards: true),
        filter: WalletHistoryFilter = .all,
        answers: [HistorySourceAnswer]
    ) throws -> Fetch {
        HistorySourceStubURLProtocol.reset(answers: answers)

        let chainAsset = ChainModelGenerator.generatePoolsChain().nativePoolsChainAsset
        let facade = AssetHistoryFacade(poolRewardsPolicy: policy)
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

private final class PoolRewardsPolicySpy: SubqueryPoolRewardsPolicyProtocol {
    let requestsPoolRewards: Bool

    @Atomic(defaultValue: 0) private(set) var refusals: Int

    init(requestsPoolRewards: Bool) {
        self.requestsPoolRewards = requestsPoolRewards
    }

    func poolRewardsRefused() {
        refusals += 1
    }
}
