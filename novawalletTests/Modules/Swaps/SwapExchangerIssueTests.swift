import XCTest
@testable import novawallet

final class SwapExchangerIssueTests: XCTestCase {
    private let assetHub = ChainModelGenerator.generateChain(
        defaultChainId: KnowChainId.polkadotAssetHub,
        generatingAssets: 1,
        addressPrefix: 0,
        assetPresicion: 10
    )

    private let ethereum = ChainModelGenerator.generateChain(
        assets: [ChainModelGenerator.generateAssetWithId(0, type: .evmNative)],
        defaultChainId: KnowChainId.ethereum,
        addressPrefix: 0,
        hasSubstrateRuntime: false,
        isEthereumBased: true
    )

    func testBelowMinimumShowsLimitInsteadOfBalanceIssue() throws {
        let dot = try XCTUnwrap(assetHub.chainAsset(for: 0))
        let limits = ExchangerPayLimits(min: 180_000_000_000, max: nil)
        let error = ExchangerQuoteError.outOfRange(reason: .belowMinimum, limits: limits, payAsset: dot)

        let issues = try detectIssues(quoteError: error, refusal: nil, balance: 50_000_000_000)

        let strings = R.string(preferredLanguages: ["en"]).localizable
        let text = strings.swapFailurePoolTradeMinimumMessage("18 \(dot.asset.symbol)")

        XCTAssertEqual(issues, [.exchangerLimit(text)])
    }

    func testNoRouteShowsRegionIssueOnlyWhenTheRefusedPairCanExchange() throws {
        for canReceive in [true, false] {
            let refusal = try XCTUnwrap(createRefusal(destinationCanReceive: canReceive))
            let issues = try detectIssues(quoteError: AssetsExchangeOperationFactoryError.noRoute, refusal: refusal)

            XCTAssertEqual(issues, [canReceive ? .exchangerRegionRefused : .quoteUnavailable])
        }
    }
}

private extension SwapExchangerIssueTests {
    func createRefusal(destinationCanReceive: Bool) -> ExchangerRegionRefusal? {
        let chains = [assetHub, ethereum].reduce(into: [ChainModel.Id: ChainModel]()) { $0[$1.chainId] = $1 }

        let catalogue = ExchangerAssetList(
            assets: [assetHub, ethereum].map {
                ExchangerListedAsset(
                    chainAssetId: ChainAssetId(chainId: $0.chainId, assetId: 0),
                    canSend: true,
                    canReceive: $0.chainId == ethereum.chainId ? destinationCanReceive : true
                )
            },
            freshUntil: 60
        )

        return ExchangerRegionRefusal(
            state: ExchangerAvailabilityState(region: .refused, catalogue: catalogue),
            chains: chains
        )
    }

    func detectIssues(
        quoteError: Error,
        refusal: ExchangerRegionRefusal?,
        balance: Balance = 1_000_000_000_000
    ) throws -> [SwapSetupViewIssue] {
        let dot = try XCTUnwrap(assetHub.chainAsset(for: 0))
        let eth = try XCTUnwrap(ethereum.chainAsset(for: 0))

        let factory = SwapIssueViewModelFactory(
            balanceViewModelFactoryFacade: BalanceViewModelFactoryFacade(
                priceAssetInfoFactory: PriceAssetInfoFactory(currencyManager: CurrencyManagerStub())
            )
        )

        let params = SwapIssueCheckParams(
            payChainAsset: dot,
            receiveChainAsset: eth,
            payAmount: 10,
            receiveAmount: nil,
            payAssetBalance: AssetBalance(
                chainAssetId: dot.chainAssetId,
                accountId: Data(repeating: 0, count: 32),
                freeInPlank: balance,
                reservedInPlank: 0,
                frozenInPlank: 0,
                edCountMode: .basedOnFree,
                transferrableMode: .regular,
                blocked: false
            ),
            receiveAssetBalance: nil,
            payAssetExistense: nil,
            receiveAssetExistense: nil,
            quoteResult: .failure(quoteError),
            fee: nil,
            isFeePending: false,
            refreshOrigin: .user,
            isPayAmountHidden: false,
            wasShowingInsufficientBalance: false,
            isAwaitingPayBalance: false,
            exchangerRefusal: refusal
        )

        return factory.detectIssues(in: params, locale: Locale(identifier: "en"))
    }
}
