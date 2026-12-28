import XCTest
import NovaAuth
import Foundation_iOS
@testable import novawallet

final class ExchangerApiClientTests: XCTestCase {
    private let usdt = ExchangerApiExamples.usdt
    private let eth = ExchangerApiExamples.eth

    func testRegionalRefusalsFollowDispatchOrderAcrossQuotesAndOrders() throws {
        let context = try ExchangerApiTestContext()
        let refused = ExchangerApiReply.envelope(451, "region_unavailable")
        context.replies = [refused, refused, .success(#"{"available":true}"#), refused]
        let client = context.createClient()
        let availability = ExchangerAvailability(
            client: client,
            applicationHandler: ApplicationHandler(),
            operationQueue: OperationQueue(),
            timeProvider: { 0 },
            logger: Logger.shared
        )
        let queue = DispatchQueue(label: "io.novawallet.tests.exchanger.region")
        var regions: [ExchangerRegionState] = []
        availability.subscribe(self, notifyingIn: queue) { regions.append($0.region) }

        let laterMark = ExchangerSendMark()
        let laterOrder = client.createOrderWrapper(for: ExchangerApiExamples.orderRequest, sendMark: laterMark)
        let checkMark = ExchangerSendMark()
        let check = client.createRegionCheckWrapper(intent: .userDriven, sendMark: checkMark)
        let quoteMark = ExchangerSendMark()
        let orderMark = ExchangerSendMark()

        XCTAssertEqual(
            context.runError(client.createQuoteWrapper(for: ExchangerApiExamples.quoteRequest, sendMark: quoteMark)),
            .regionRefused
        )
        XCTAssertEqual(
            context.runError(client.createOrderWrapper(for: ExchangerApiExamples.orderRequest, sendMark: orderMark)),
            .regionRefused
        )
        let answer = try context.run(check)
        availability.apply(answer: answer, for: checkMark)
        availability.refuseRegion(for: quoteMark)
        availability.refuseRegion(for: orderMark)
        XCTAssertEqual(queue.sync { regions }, [.none, .available])

        XCTAssertEqual(context.runError(laterOrder), .regionRefused)
        availability.refuseRegion(for: laterMark)
        availability.apply(answer: answer, for: checkMark)
        XCTAssertEqual(queue.sync { regions }, [.none, .available, .refused])
    }

    func testInconclusiveCheckDoesNotSupersedePendingRefusal() throws {
        let context = try ExchangerApiTestContext()
        let availability = ExchangerAvailability(
            client: context.createClient(),
            applicationHandler: ApplicationHandler(),
            operationQueue: OperationQueue(),
            timeProvider: { 0 },
            logger: Logger.shared
        )
        let queue = DispatchQueue(label: "io.novawallet.tests.exchanger.inconclusive")
        var regions: [ExchangerRegionState] = []
        availability.subscribe(self, notifyingIn: queue) { regions.append($0.region) }

        let quoteMark = ExchangerSendMark()
        quoteMark.markSent()
        availability.apply(answer: .inconclusive, for: ExchangerSendMark())
        availability.refuseRegion(for: quoteMark)

        XCTAssertEqual(queue.sync { regions }, [.none, .refused])
    }

    func testRegionCheckAndAssetsExamplesDecode() throws {
        let context = try ExchangerApiTestContext()
        context.replies = [
            .success(#"{"available":true}"#),
            .success(ExchangerApiExamples.assets, cacheControl: "public, max-age=60")
        ]
        let client = context.createClient()

        XCTAssertEqual(try context.run(client.createRegionCheckWrapper(intent: .userDriven)), .available)
        let assets = try context.run(client.createAssetsWrapper(intent: .background))

        XCTAssertEqual(assets.assets, [ExchangerListedAsset(chainAssetId: usdt.chainAssetId, canSend: true, canReceive: true)])
        XCTAssertEqual(assets.freshUntil, 60)
        XCTAssertEqual(context.sentRequests.map(\.intent), [.userDriven, .background])
    }

    func testAssetRowsThatFailToDecodeAreSkipped() throws {
        let context = try ExchangerApiTestContext()
        let validRow = #"{"chainId":"eip155:1","assetId":0,"send":false,"receive":true}"#
        context.replies = [.success(#"{"assets":[\#(validRow),{"chainId":"eip155:1","assetId":"0","send":true,"receive":true},null]}"#)]
        let client = context.createClient()

        XCTAssertEqual(
            try context.run(client.createAssetsWrapper(intent: .userDriven)).assets,
            [ExchangerListedAsset(chainAssetId: eth.chainAssetId, canSend: false, canReceive: true)]
        )
    }

    func testQuoteExampleDecodesAtTheAssetPrecisions() throws {
        let context = try ExchangerApiTestContext()
        context.replies = [.success(ExchangerApiExamples.quote)]
        let client = context.createClient()

        let quote = try context.run(client.createQuoteWrapper(for: ExchangerApiExamples.quoteRequest))

        XCTAssertEqual(quote, .quote(ExchangerQuote(
            pair: ExchangerPair(pay: usdt.chainAssetId, receive: eth.chainAssetId),
            payAmount: 100_000_000,
            receiveEstimate: 42_113_900_000_000_000,
            limits: ExchangerPayLimits(min: 287_800, max: nil),
            durationMinutes: 10 ... 60,
            warning: nil
        )))

        try assertBody(context.sentRequests.first?.body, fields: ["payAmount": "100"])
    }

    func testBuyQuoteSendsOnlyTheReceiveAmount() throws {
        let context = try ExchangerApiTestContext()
        context.replies = [.success(ExchangerApiExamples.quote)]
        let request = ExchangerQuoteRequest(
            payAsset: usdt,
            receiveAsset: eth,
            requested: .receive(42_113_900_000_000_000)
        )

        _ = try context.run(context.createClient().createQuoteWrapper(for: request))

        try assertBody(context.sentRequests.first?.body, fields: ["receiveAmount": "0.0421139"])
    }

    func testOrderExamplesDecodeWithoutRevealingTheOrderId() throws {
        let context = try ExchangerApiTestContext()
        let request = ExchangerApiExamples.orderRequest
        let response = ExchangerApiExamples.createdOrder.replacingOccurrences(
            of: #""payAmount":"100""#,
            with: #""payAmount":"101""#
        )
        context.replies = [.success(response), .success(ExchangerApiExamples.orderState)]
        let client = context.createClient()

        let order = try context.run(client.createOrderWrapper(for: request))
        let status = try context.run(client.createOrderStatusWrapper(
            orderId: order.orderId,
            orderKey: order.orderKey,
            intent: .background
        ))

        try assertBody(context.sentRequests.first?.body, fields: [
            "payAmount": "100", "payoutAddress": "0x…", "refundAddress": "14Gj…"
        ])

        XCTAssertEqual(order.state, .awaitingDeposit)
        XCTAssertEqual(order.sentPayAmount, ExchangerAmount(text: "100"))
        XCTAssertEqual(order.payAmount, ExchangerAmount(text: "101"))
        XCTAssertEqual(order.receiveEstimate, 42_113_900_000_000_000)

        let reviewed = ExchangerRateBand.Amounts(pay: 100_000_000, receive: 42_113_900_000_000_000)
        XCTAssertThrowsError(
            try ExchangerOrderVerifier.verify(order, against: request, reviewed: reviewed, band: .standard)
        ) { error in
            XCTAssertEqual(error as? ExchangerOrderVerificationError, .payAmountMismatch)
        }

        XCTAssertFalse(String(describing: order).contains(order.orderId))
        XCTAssertFalse(String(reflecting: order).contains(ExchangerApiExamples.orderKey))
        XCTAssertEqual(context.sentRequests.map(\.headers), [[:], ["X-Order-Key": ExchangerApiExamples.orderKey]])
        XCTAssertEqual(status.state, .confirming)
        XCTAssertEqual(status.payAmount.actual, ExchangerAmount(text: "100"))
        XCTAssertNil(status.receiveAmount.actual)
        XCTAssertEqual(context.sentPaths, ["/v1/exchanger-a/orders", "/v1/exchanger-a/orders/0123456789abcd"])
    }

    func testOrderCreationIsSentOnceWhateverTheFailure() throws {
        try assertOrderSentOnce(answering: .envelope(502, "upstream_unavailable"), fails: .orderMayExist)
        try assertOrderSentOnce(answering: .envelope(503, "rate_limited"), fails: .orderMayExist)
        try assertOrderSentOnce(answering: .success(#"{"orderId":"0123456789abcd"}"#), fails: .orderMayExist)
        try assertOrderSentOnce(answering: .failure(NovaAuthError.transport(.timedOut)), fails: .orderMayExist)
        try assertOrderSentOnce(answering: .envelope(503, "client_address_unavailable"), fails: .notCreated)
        try assertOrderSentOnce(answering: .failure(NovaAuthError.authorizationDenied(requestID: nil)), fails: .notCreated)
    }

    private func assertBody(_ body: Data?, fields: [String: String], line: UInt = #line) throws {
        var expected: [String: Any] = fields
        expected["from"] = ["chainId": usdt.chainAssetId.chainId, "assetId": 1] as [String: Any]
        expected["to"] = ["chainId": "eip155:1", "assetId": 0] as [String: Any]

        // Compare sorted JSON so 0 and 1 cannot pass as false and true via NSNumber equality.
        let actual = try JSONSerialization.jsonObject(with: XCTUnwrap(body))
        XCTAssertEqual(
            try JSONSerialization.data(withJSONObject: actual, options: .sortedKeys),
            try JSONSerialization.data(withJSONObject: expected, options: .sortedKeys),
            line: line
        )
    }

    private func assertOrderSentOnce(answering reply: ExchangerApiReply, fails expectedError: ExchangerApiError, line: UInt = #line) throws {
        let context = try ExchangerApiTestContext()
        context.replies = [reply]
        let client = context.createClient()

        XCTAssertEqual(context.runError(client.createOrderWrapper(for: ExchangerApiExamples.orderRequest)), expectedError, line: line)
        XCTAssertEqual(context.sentPaths, ["/v1/exchanger-a/orders"], line: line)
    }
}
