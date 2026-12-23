import XCTest
@testable import novawallet

final class SwapHistoryRecordDisplayTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testMixedRefundOmitsUnknownAmountAndKeepsReportedPartialAmount() {
        func message(amount: String?) -> String {
            SwapOrderPresentation.refundMessage(
                amount: amount,
                token: "DOT",
                network: "Polkadot",
                originalPayment: "50 USDC",
                locale: Locale(identifier: "en")
            )
        }

        let unknown = message(amount: nil)
        XCTAssertTrue(unknown.contains("DOT"))
        XCTAssertTrue(unknown.contains("Polkadot"))
        XCTAssertFalse(unknown.contains("50"))

        let partial = message(amount: "9.8 DOT")
        XCTAssertTrue(partial.contains("9.8 DOT"))
        XCTAssertTrue(partial.contains("50 USDC"))
    }

    func testMixedRefundUsesUpdatedSpendOnlyAfterSettlement() {
        let refund = order(state: .refunded, localPhase: .handedOff)
        var mixed = record(order: refund, routeKind: .mixed)
        var exchange = SwapExecutionState.Exchange(operationIndex: 1, recordId: mixed.localId, record: nil)

        XCTAssertNil(SwapExecutionState.exchanging(exchange).settledAmountIn)

        mixed.amountIn = 99
        exchange.record = mixed
        XCTAssertNil(SwapExecutionState.exchanging(exchange).settledAmountIn)

        mixed.status = .refunded
        exchange.record = mixed
        XCTAssertEqual(SwapExecutionState.exchanging(exchange).settledAmountIn, 99)
    }

    func testDirectRefundAndPendingMixedExchangeKeepQuotedInput() {
        var direct = record(order: order(state: .refunded, localPhase: .handedOff))
        direct.status = .refunded
        let pending = record(order: order(state: .confirming, localPhase: .handedOff), routeKind: .mixed)

        for record in [direct, pending] {
            let index = record.routeKind == .mixed ? 1 : 0
            let exchange = SwapExecutionState.Exchange(operationIndex: index, recordId: record.localId, record: record)

            XCTAssertNil(SwapExecutionState.exchanging(exchange).settledAmountIn)
        }
    }

    func testDepositEvidenceStaysAfterLaterAnswersDropIt() {
        var notFunded = order(localPhase: .depositFailed)

        notFunded.tracked = notFunded.tracked
            .merging(status(depositTxHash: "0xdeposit"), now: now)
            .merging(status(depositTxHash: nil), now: now.addingTimeInterval(30))

        XCTAssertTrue(notFunded.hasDepositEvidence)
        XCTAssertEqual(record(order: notFunded).displayStatus(at: now), .pending)
    }

    func testDepositProvenAbsentNeedsNotFundedPhaseAwaitingStateAndNoEvidence() {
        let cases: [(ExchangerOrderRecord, Bool)] = [
            (order(localPhase: .depositFailed), true),
            (order(localPhase: .depositFailed, reached: [.awaitingDeposit, .expired]), true),
            (order(localPhase: .depositSigning), false),
            (order(localPhase: .handedOff), false),
            (order(state: .expired, localPhase: .depositFailed), false),
            (order(localPhase: .depositFailed, reached: [.confirming]), false),
            (order(localPhase: .depositFailed, providerDepositTxHash: "0xdeposit"), false),
            (order(localPhase: .depositFailed, payAmountActual: ExchangerAmount(units: 1, scale: 0)), false)
        ]

        for (index, (order, expected)) in cases.enumerated() {
            XCTAssertEqual(order.isDepositProvenAbsent, expected, "case \(index)")
            XCTAssertEqual(record(order: order).displayStatus(at: now), expected ? .failed : .pending, "case \(index)")
        }
    }

    func testFailedRecordWithoutSubmittedFailingStepShowsNoTransactionHash() {
        let failed = onChainRecord(status: .failed, txHashes: [txHash("0x01"), txHash("0x02")])

        XCTAssertNil(failed.displayTxHash)
    }

    func testDelayedPendingRecordShowsItsTransactionHash() {
        let delayed = onChainRecord(status: .pending, txHashes: [txHash("0x01", kind: .delayed)])

        XCTAssertEqual(delayed.displayTxHash?.hash, "0x01")
    }

    func testFailedRecordShowsItsFailingStepHashOnTheChainItRanOn() {
        let failingStep = SwapHistoryTxHash(chainId: "hydration", hash: "0x02", kind: .failed)
        let failed = onChainRecord(status: .failed, txHashes: [txHash("0x01"), failingStep])

        XCTAssertEqual(failed.displayTxHash, failingStep)
    }

    func testHistoricalPriceUsesCreationTimeAndSelectedCurrency() {
        let swap = onChainRecord(status: .completed, txHashes: [])
        let history = PriceHistory(currencyId: 1, items: [
            PriceHistoryItem(startedAt: 1_799_999_400, value: 4.2),
            PriceHistoryItem(startedAt: 1_799_999_401, value: 0)
        ])
        let prices = SwapHistoryPrices(currencyId: 1, calculators: ["polkadot": TokenPriceCalculator(history: history)])

        let price = prices.price(for: chainAsset, at: swap.createdAt)

        XCTAssertEqual(price?.price, "4.2")
        XCTAssertEqual(price?.currencyId, 1)
        XCTAssertNil(prices.price(for: chainAsset, at: swap.createdAt.addingTimeInterval(-1)))
        XCTAssertNil(prices.price(for: chainAsset, at: swap.createdAt.addingTimeInterval(1)))

        let switchedCurrency = SwapHistoryPrices(currencyId: 2, calculators: prices.calculators)
        XCTAssertNil(switchedCurrency.price(for: chainAsset, at: swap.createdAt))

        let missingCalculator = SwapHistoryPrices(currencyId: 1, calculators: [:])
        XCTAssertNil(missingCalculator.price(for: chainAsset, at: swap.createdAt))
    }

    func testLastPriceExpiresOneDayAfterItsTimestamp() {
        let history = PriceHistory(currencyId: 1, items: [
            PriceHistoryItem(startedAt: UInt64(now.timeIntervalSince1970), value: 5)
        ])
        let prices = SwapHistoryPrices(currencyId: 1, calculators: ["polkadot": TokenPriceCalculator(history: history)])

        XCTAssertEqual(prices.price(for: chainAsset, at: now.addingTimeInterval(1))?.price, "5")
        XCTAssertNil(prices.price(for: chainAsset, at: now.addingTimeInterval(.secondsInDay)))
    }
}

private extension SwapHistoryRecordDisplayTests {
    var chainAsset: ChainAsset {
        let asset = AssetModel(
            assetId: 0,
            icon: nil,
            name: "Polkadot",
            symbol: "DOT",
            precision: 10,
            priceId: "polkadot",
            stakings: nil,
            type: nil,
            typeExtras: nil,
            buyProviders: nil,
            sellProviders: nil,
            source: .remote
        )
        let chain = ChainModelGenerator.generateChain(assets: [asset], defaultChainId: "polkadot", addressPrefix: 0)
        return ChainAsset(chain: chain, asset: asset)
    }

    func record(order: ExchangerOrderRecord, routeKind: SwapHistoryRouteKind = .exchanger) -> SwapHistoryRecord {
        SwapHistoryRecord(
            localId: UUID(),
            metaId: "wallet",
            createdAt: now.addingTimeInterval(-600),
            payChainAssetId: order.payAsset,
            receiveChainAssetId: order.receiveAsset,
            feeChainAssetId: order.payAsset,
            amountIn: 10_000_000_000,
            amountOutEstimate: 1_000_000_000_000_000,
            routeKind: routeKind,
            legs: [],
            order: order
        )
    }

    func onChainRecord(status: SwapHistoryStatus, txHashes: [SwapHistoryTxHash]) -> SwapHistoryRecord {
        SwapHistoryRecord(
            localId: UUID(),
            metaId: "wallet",
            createdAt: now.addingTimeInterval(-600),
            payChainAssetId: ChainAssetId(chainId: "polkadot", assetId: 0),
            receiveChainAssetId: ChainAssetId(chainId: "hydration", assetId: 1),
            feeChainAssetId: ChainAssetId(chainId: "polkadot", assetId: 0),
            amountIn: 10_000_000_000,
            amountOutEstimate: 1_000_000,
            routeKind: .onChain,
            status: status,
            legs: [],
            txHashes: txHashes
        )
    }

    func txHash(_ hash: ExtrinsicHash, kind: SwapHistoryTxHash.Kind? = nil) -> SwapHistoryTxHash {
        SwapHistoryTxHash(chainId: "polkadot", hash: hash, kind: kind)
    }

    func order(
        state: ExchangerOrderState = .awaitingDeposit,
        localPhase: ExchangerLocalPhase,
        reached: [ExchangerOrderState] = [],
        providerDepositTxHash: String? = nil,
        payAmountActual: ExchangerAmount? = nil
    ) -> ExchangerOrderRecord {
        ExchangerOrderRecord(
            orderId: "order0000000001",
            orderKey: ExchangerApiExamples.orderCredential,
            payAsset: ChainAssetId(chainId: "polkadot", assetId: 0),
            receiveAsset: ChainAssetId(chainId: "ethereum", assetId: 0),
            payAmount: ExchangerAmount(units: 1, scale: 0),
            depositAddress: "deposit",
            payoutAddress: "payout",
            refundAddress: "refund",
            localPhase: localPhase,
            tracked: ExchangerOrderTrackedState(
                state: state,
                pollAfterSeconds: 30,
                nextCheckAt: now,
                payAmountActual: payAmountActual,
                providerDepositTxHash: providerDepositTxHash,
                stageReachedAt: Dictionary(uniqueKeysWithValues: reached.map { ($0.rawValue, now) })
            )
        )
    }

    func status(depositTxHash: String?) -> ExchangerOrderStatus {
        ExchangerOrderStatus(
            orderId: "order0000000001",
            state: .awaitingDeposit,
            pollAfterSeconds: 30,
            payAmount: ExchangerAmountPair(expected: nil, actual: nil),
            receiveAmount: ExchangerAmountPair(expected: nil, actual: nil),
            depositAddress: nil,
            payoutAddress: nil,
            refundAddress: nil,
            depositTxHash: depositTxHash,
            payoutTxHash: nil,
            refund: ExchangerRefund(amount: nil, txHash: nil),
            createdAt: nil,
            updatedAt: nil
        )
    }
}
