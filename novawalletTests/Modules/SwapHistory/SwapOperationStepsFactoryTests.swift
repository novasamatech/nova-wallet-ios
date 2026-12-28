import XCTest
@testable import novawallet

final class SwapOperationStepsFactoryTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let factory = SwapOperationStepsFactory()

    func testExchangingOrderShowsReachedStagesAndRunningPayout() {
        let steps = factory.createSteps(
            for: order(.exchanging, reached: [.confirming]),
            refundDetails: nil,
            locale: .current
        )

        let time = factory.timeFormatter.value(for: .current).string(from: now)

        XCTAssertEqual(steps.map(\.kind), ["done", "done", "inProgress"])
        XCTAssertEqual(steps.map(\.time), [time.approximatelyEqual(), time, nil])
    }

    func testExpiredOrderFailsDepositAndLeavesLaterStagesNotRun() {
        let steps = factory.createSteps(for: order(.expired, reached: []), refundDetails: nil, locale: .current)

        XCTAssertEqual(steps.map(\.kind), ["failed", "notRun", "notRun"])
    }
}

private extension SwapOperationStepsFactoryTests {
    func order(_ state: ExchangerOrderState, reached: [ExchangerOrderState]) -> ExchangerOrderRecord {
        ExchangerOrderRecord(
            orderId: "order0000000001",
            payAsset: ChainAssetId(chainId: "polkadot", assetId: 0),
            receiveAsset: ChainAssetId(chainId: "ethereum", assetId: 0),
            payAmount: ExchangerAmount(units: 500, scale: 0),
            depositAddress: "deposit",
            payoutAddress: "payout",
            refundAddress: "refund",
            localPhase: .handedOff,
            depositTxHash: nil,
            finalHandledAt: nil,
            tracked: ExchangerOrderTrackedState(
                state: state,
                pollAfterSeconds: 30,
                nextCheckAt: now,
                stageReachedAt: Dictionary(uniqueKeysWithValues: reached.map { ($0.rawValue, now) }),
                notFoundCount: 0
            )
        )
    }
}

private extension SwapExecutionStepViewModel {
    var kind: String {
        switch status {
        case .done: "done"
        case .inProgress: "inProgress"
        case .failed: "failed"
        case .attention: "attention"
        case .refunded: "refunded"
        case .notRun: "notRun"
        }
    }
}

final class SwapExecutionViewModelFactoryTests: XCTestCase {
    private let factory = SwapExecutionViewModelFactory()

    func testProgressUsesSymbolsOnChainAndFormattedAmountsForExchangeRoutes() {
        let input = CommissionTestFixtures.chainAsset(0).asset.symbol
        let output = CommissionTestFixtures.chainAsset(1).asset.symbol
        let network = CommissionTestFixtures.chain.name

        for language in ["en", "fr"] {
            let locale = Locale(identifier: language)
            let strings = R.string(preferredLanguages: [language]).localizable

            assertProgress(
                labels: [.swap, .transfer],
                expectedTitles: [
                    strings.swapsExecutionSwapDetails(input, output, network),
                    strings.swapsExecutionTransferDetails(input, network)
                ],
                total: 2,
                locale: locale
            )
            assertProgress(
                labels: [.exchange],
                expectedTitles: [strings.swapsExecutionTransferDetails("12 DOT", ExchangerProviderInfo.name)],
                total: 3,
                locale: locale
            )
            assertProgress(
                labels: [.swap, .exchange],
                expectedTitles: [
                    strings.swapsExecutionSwapDetails("12 DOT", output, network),
                    strings.swapsExecutionExchangeDetails("11 DOT", output)
                ],
                total: 2,
                locale: locale
            )
            assertProgress(
                labels: [.transfer, .swap, .exchange],
                expectedTitles: [
                    strings.swapsExecutionTransferDetails("12 DOT", network),
                    strings.swapsExecutionSwapDetails("11 DOT", output, network),
                    strings.swapsExecutionExchangeDetails("5 USDC", output)
                ],
                total: 3,
                locale: locale
            )
        }
    }

    func testHandoffShowsProviderStagesWithoutCountdownBeforeIdArrives() {
        let locale = Locale(identifier: "en")
        let presentation = SwapOrderPresentation(
            record: nil,
            receivePrecision: 10,
            depositPrecision: 10,
            isConnectionLost: false
        )
        let context = SwapExecutionOrderContext(
            presentation: presentation,
            operationIndex: 0,
            mixedTitles: nil,
            duration: nil,
            receivedAmount: "12 DOT",
            refundDetails: nil,
            refundMessage: "",
            viewedAssetSymbol: nil
        )

        let model = factory.createOrderViewModel(from: context, locale: locale)

        guard case let .waiting(waiting) = model.execution else {
            return XCTFail("Expected provider stage after handoff")
        }

        XCTAssertNil(model.exchangeId)
        XCTAssertEqual(model.steps.map(\.kind), ["inProgress", "notRun", "notRun"])
        XCTAssertEqual(waiting.currentStage, model.steps.first?.title)
    }
}

private extension SwapExecutionViewModelFactoryTests {
    func assertProgress(
        labels: [AssetExchangeMetaOperationLabel],
        expectedTitles: [String],
        total: Int,
        locale: Locale
    ) {
        let operations = labels.map { CommissionTestFixtures.metaOperation(amountIn: 100, amountOut: 90, label: $0) }
        let quote = AssetExchangeQuote(
            route: CommissionTestFixtures.createRoute(labels.map(\.edgeType), amount: 100),
            metaOperations: operations,
            metaOperationIndexByEdge: Array(labels.indices),
            executionTimes: [],
            commission: nil
        )
        let amounts = ["12 DOT", "11 DOT", "5 USDC"]
        let titles = factory.createOperationTitles(quote: quote, amountIn: { amounts[$0] }, locale: locale)
        let strings = R.string(preferredLanguages: [locale.identifier]).localizable

        XCTAssertEqual(titles, expectedTitles)

        for (index, title) in titles.enumerated() {
            let model = factory.createInProgressViewModel(
                from: quote,
                currentOperationIndex: index,
                currentOperation: title,
                remainedTime: 3.1,
                locale: locale
            )

            guard case let .inProgress(progress) = model else {
                return XCTFail("Expected a countdown before handoff")
            }

            XCTAssertEqual(progress.currentOperation, title)
            let details = strings.commonOf(String(index + 1), strings.commonOperations(format: total))
            XCTAssertEqual(progress.details, details)
            XCTAssertEqual(progress.remainedTimeViewModel.duration, 4)
            XCTAssertEqual(progress.remainedTimeViewModel.units, strings.secTimeUnits())
        }
    }
}

private extension AssetExchangeMetaOperationLabel {
    var edgeType: AssetExchangeEdgeType {
        switch self {
        case .swap: .hydraSwap
        case .transfer: .crossChain
        case .exchange: .exchanger
        }
    }
}
