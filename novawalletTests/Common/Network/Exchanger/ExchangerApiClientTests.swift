import XCTest
import NovaAuth
@testable import novawallet

final class ExchangerApiClientTests: XCTestCase {
    private let usdt = ExchangerApiExamples.usdt
    private let eth = ExchangerApiExamples.eth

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

        let body = try XCTUnwrap(context.sentRequests.first?.body)
        let sentJson = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? NSDictionary)
        XCTAssertEqual(sentJson, [
            "from": ["chainId": usdt.chainAssetId.chainId, "assetId": 1],
            "to": ["chainId": "eip155:1", "assetId": 0],
            "payAmount": "100"
        ])
    }

    func testOrderExamplesDecodeWithoutRevealingTheOrderId() throws {
        let context = try ExchangerApiTestContext()
        context.replies = [.success(ExchangerApiExamples.createdOrder), .success(ExchangerApiExamples.orderState)]
        let client = context.createClient()

        let order = try context.run(client.createOrderWrapper(for: ExchangerApiExamples.orderRequest))
        let status = try context.run(client.createOrderStatusWrapper(orderId: order.orderId, intent: .background))

        XCTAssertEqual(order.state, .awaitingDeposit)
        XCTAssertEqual(order.payAmount, order.sentPayAmount)
        XCTAssertEqual(order.receiveEstimate, 42_113_900_000_000_000)
        XCTAssertFalse(String(describing: order).contains(order.orderId))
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

    private func assertOrderSentOnce(answering reply: ExchangerApiReply, fails expectedError: ExchangerApiError, line: UInt = #line) throws {
        let context = try ExchangerApiTestContext()
        context.replies = [reply]
        let client = context.createClient()

        XCTAssertEqual(context.runError(client.createOrderWrapper(for: ExchangerApiExamples.orderRequest)), expectedError, line: line)
        XCTAssertEqual(context.sentPaths, ["/v1/exchanger-a/orders"], line: line)
    }
}
