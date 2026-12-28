import Foundation_iOS
import UIKit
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
        assets: [
            ChainModelGenerator.generateAssetWithId(0, symbol: "ETH", assetPresicion: 18, type: .evmNative),
            ChainModelGenerator.generateAssetWithId(1, symbol: "USDC", assetPresicion: 6, type: .evmAsset)
        ],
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

extension SwapExchangerIssueTests {
    func testMaxBalanceDropBeforeFirstQuoteReplacesPaymentBeforeEstimatingGas() throws {
        let interactor = FeeInteractor()
        let (presenter, view) = try createForm(paying: 1, interactor: interactor)
        let token = try XCTUnwrap(ethereum.chainAsset(for: 1))
        let eth = try XCTUnwrap(ethereum.chainAsset(for: 0))
        presenter.didReceive(balance: balance(100_000_000_000_000_000, for: eth), for: eth.chainAssetId)
        presenter.didReceive(balance: balance(200_000_000, for: token), for: token.chainAssetId)
        view.rootView.payHeaderView.maxButton.sendActions(for: .touchUpInside)
        let initial = try XCTUnwrap(interactor.quoteRequests.last)
        XCTAssertEqual(initial.amount, 200_000_000)

        presenter.didReceive(balance: balance(150_000_000, for: token), for: token.chainAssetId)
        try deliverQuote(to: presenter, for: initial)

        XCTAssertEqual(view.rootView.payAmountInputView.textInputView.inputViewModel?.decimalAmount, 150)
        XCTAssertNil(presenter.receiveAmountInput)
        XCTAssertFalse(view.rootView.actionButton.isUserInteractionEnabled)
        XCTAssertTrue(interactor.feeRequests.isEmpty)
        XCTAssertEqual(interactor.quoteRequests.map(\.amount), [200_000_000, 150_000_000])

        try deliverQuote(to: presenter)
        XCTAssertEqual(presenter.receiveAmountInput, 0.075)
        XCTAssertEqual(interactor.feeRequests.map(\.amountIn), [150_000_000])
        XCTAssertFalse(view.rootView.actionButton.isUserInteractionEnabled)

        try deliverFee(to: presenter, for: XCTUnwrap(interactor.feeRequests.first))
        XCTAssertTrue(view.rootView.actionButton.isUserInteractionEnabled)
    }

    func testFlipToUnfundedTokenKeepsBuyQuoteWithoutRequestingGas() throws {
        let interactor = FeeInteractor()
        let (presenter, view) = try createForm(paying: 0, interactor: interactor)
        let token = try XCTUnwrap(ethereum.chainAsset(for: 1))
        presenter.didReceive(balance: balance(0, for: token), for: token.chainAssetId)
        presenter.updatePayAmount(0.01)

        view.rootView.switchButton.sendActions(for: .touchUpInside)
        try deliverQuote(to: presenter)

        XCTAssertEqual(presenter.getQuoteArgs()?.direction, .buy)
        XCTAssertEqual(presenter.getSpendingInputAmount(), 20)
        XCTAssertTrue(interactor.feeRequests.isEmpty)
        XCTAssertFalse(presenter.isFeePending)
        XCTAssertTrue(view.rootView.detailsView.networkFeeCell.isHidden)
        XCTAssertFalse(view.rootView.depositTokenButton.isHidden)
        XCTAssertFalse(view.rootView.actionButton.isUserInteractionEnabled)
    }

    func testTokenQuoteBeforeBalanceWaitsForFundingAndCancelsIfBalanceDrops() throws {
        let interactor = FeeInteractor()
        let (presenter, view) = try createForm(paying: 1, interactor: interactor)
        let token = try XCTUnwrap(ethereum.chainAsset(for: 1))
        presenter.updatePayAmount(20)
        try deliverQuote(to: presenter)

        XCTAssertTrue(interactor.feeRequests.isEmpty)
        XCTAssertTrue(presenter.isFeePending)
        presenter.didReceive(balance: balance(19_999_999, for: token), for: token.chainAssetId)
        XCTAssertTrue(interactor.feeRequests.isEmpty)
        XCTAssertFalse(presenter.isFeePending)
        XCTAssertEqual(presenter.receiveAmountInput, 0.01)
        XCTAssertTrue(view.rootView.detailsView.networkFeeCell.isHidden)

        presenter.didReceive(balance: balance(20_000_000, for: token), for: token.chainAssetId)
        XCTAssertEqual(interactor.feeRequests.map(\.amountIn), [20_000_000])
        XCTAssertTrue(presenter.isFeePending)
        XCTAssertFalse(view.rootView.detailsView.networkFeeCell.isHidden)

        let cancellations = interactor.cancellations
        presenter.didReceive(balance: balance(0, for: token), for: token.chainAssetId)
        XCTAssertGreaterThan(interactor.cancellations, cancellations)
        XCTAssertFalse(presenter.isFeePending)
        XCTAssertTrue(view.rootView.detailsView.networkFeeCell.isHidden)
    }
}

private extension SwapExchangerIssueTests {
    func balance(_ amount: Balance, for asset: ChainAsset) -> AssetBalance {
        AssetBalance(
            chainAssetId: asset.chainAssetId, accountId: Data(repeating: 1, count: 20),
            freeInPlank: amount, reservedInPlank: 0, frozenInPlank: 0,
            edCountMode: .basedOnFree, transferrableMode: .regular, blocked: false
        )
    }

    func deliverFee(to presenter: SwapSetupPresenter, for route: AssetExchangeRoute) throws {
        let eth = try XCTUnwrap(ethereum.chainAsset(for: 0))
        let operationFee = AssetExchangeOperationFee(
            extrinsicFee: ExtrinsicFee(amount: 100_000_000_000_000, payer: nil, weight: .zero),
            feeAsset: eth.chainAssetId
        )
        let fee = AssetExchangeFee(
            route: route, operationFees: [operationFee], intermediateFeesInAssetIn: 0,
            slippage: presenter.slippage, feeAssetId: eth.chainAssetId, commission: nil
        )
        presenter.didReceive(fee: fee, feeChainAssetId: eth.chainAssetId)
    }

    func deliverQuote(to presenter: SwapSetupPresenter, for request: AssetConversion.QuoteArgs? = nil) throws {
        let args = try XCTUnwrap(request ?? presenter.getQuoteArgs())
        let pay = try XCTUnwrap(presenter.getPayChainAsset())
        let receive = try XCTUnwrap(presenter.getReceiveChainAsset())
        let edge = StubAssetExchangeEdge(origin: args.assetIn, destination: args.assetOut, type: .exchanger, chain: ethereum)
        let weiPerMicroUSDC: Balance = 500_000_000
        let item = AssetExchangeRouteItem(
            edge: AnyAssetExchangeEdge(edge),
            amount: args.amount,
            quote: args.direction == .sell ? args.amount * weiPerMicroUSDC : args.amount / weiPerMicroUSDC
        )
        let route = AssetExchangeRoute(items: [item], amount: args.amount, direction: args.direction)
        let operation = ExchangerMetaOperation(
            assetIn: pay,
            assetOut: receive,
            amountIn: route.amountIn,
            amountOut: route.amountOut,
            requiresOriginAccountKeepAlive: false
        )
        let quote = AssetExchangeQuote(
            route: route, metaOperations: [operation], metaOperationIndexByEdge: [0],
            executionTimes: [60], commission: nil
        )
        presenter.didReceive(quote: quote, for: args)
    }

    func createForm(
        paying id: AssetModel.Id,
        interactor: FeeInteractor
    ) throws -> (SwapSetupPresenter, SwapSetupViewController) {
        let wallet = AccountGenerator.generateMetaAccount()
        let state = SwapTokensFlowState.createForTests(wallet: wallet)
        let flow = SwapExecutionPresentedFlowHandler(flowState: state, completionClosure: nil)
        let wireframe = SwapSetupWireframe(
            state: state,
            tokenSelectionFlow: SwapTokenSelectFlow(state: state, formReloader: flow, visit: .init(source: .swapsTab)),
            flowHandler: flow
        )
        let prices = PriceAssetInfoFactory(currencyManager: CurrencyManagerStub())
        let balances = BalanceViewModelFactoryFacade(priceAssetInfoFactory: prices)
        let difference = SwapPriceDifferenceModelFactory(config: .defaultConfig)
        let percent = NumberFormatter.percentSingle.localizableResource()
        let presenter = SwapSetupPresenter(
            initState: SwapSetupInitState(
                payChainAsset: try XCTUnwrap(ethereum.chainAsset(for: id)),
                receiveChainAsset: try XCTUnwrap(ethereum.chainAsset(for: id == 0 ? 1 : 0))
            ),
            interactor: interactor,
            wireframe: wireframe,
            confirmation: wireframe,
            viewModelFactory: SwapsSetupViewModelFactory(
                balanceViewModelFactoryFacade: balances,
                priceAssetInfoFactory: prices,
                issuesViewModelFactory: SwapIssueViewModelFactory(balanceViewModelFactoryFacade: balances),
                networkViewModelFactory: NetworkViewModelFactory(),
                assetIconViewModelFactory: AssetIconViewModelFactory(),
                priceDifferenceModelFactory: difference,
                percentFormatter: percent
            ),
            priceDiffModelFactory: difference,
            dataValidatingFactory: SwapDataValidatorFactory(
                presentable: wireframe, balanceViewModelFactoryFacade: balances, percentFormatter: percent
            ),
            priceStore: state.priceStore,
            localizationManager: LocalizationManager.shared,
            selectedWallet: wallet,
            slippageConfig: .defaultConfig,
            placement: .swapsTab,
            logger: Logger.shared
        )
        let view = SwapSetupViewController(
            presenter: presenter, chartViewProvider: ChartStub(), placement: .swapsTab,
            applicationHandler: ApplicationHandler(),
            localizationManager: LocalizationManager.shared
        )
        presenter.view = view
        view.loadViewIfNeeded()
        view.beginAppearanceTransition(true, animated: false)
        view.endAppearanceTransition()
        XCTAssertTrue(view.isFrontmost)
        return (presenter, view)
    }
}

private final class ChartStub: UIViewController, AssetPriceChartCompactProviderProtocol {
    weak var expansionDelegate: AssetPriceChartExpansionDelegate?
    func getProposedHeight() -> CGFloat { 0 }
    func setExpansion(isExpanded _: Bool, isExpandable _: Bool, animated _: Bool) {}
}

private final class FeeInteractor: SwapSetupInteractorInputProtocol {
    var quoteRequests: [AssetConversion.QuoteArgs] = []
    var feeRequests: [AssetExchangeRoute] = []
    var cancellations = 0

    func calculateFee(for route: AssetExchangeRoute, slippage _: BigRational, feeAsset _: ChainAsset) {
        feeRequests.append(route)
    }

    func cancelFeeCalculation() { cancellations += 1 }
    func setup() {}
    func refreshPricesIfStale() {}
    func checkAddedPayAccount(onUnsupported _: @escaping () -> Void) {}
    func cancelPayAccountCheck() {}
    func update(receiveChainAsset _: ChainAsset?) {}
    func update(payChainAsset _: ChainAsset?) {}
    func update(feeChainAsset _: ChainAsset?) {}
    func estimateMaxFee(for _: AssetConversion.QuoteArgs, slippage _: BigRational, feeAsset _: ChainAsset) {}
    func cancelMaxFeeEstimate() {}
    func saveChartPeriod(_: PriceHistoryPeriod) {}
    func calculateQuote(for args: AssetConversion.QuoteArgs, scope _: AssetExchangeQuoteScope) {
        quoteRequests.append(args)
    }

    func retryAssetBalanceExistenseFetch(for _: ChainAsset) {}
    func requestValidatingQuote(
        for _: AssetConversion.QuoteArgs, scope _: AssetExchangeQuoteScope,
        completion _: @escaping (Result<AssetExchangeQuote, Error>) -> Void
    ) {}
    func requestValidatingPoolTradeLimits(
        for _: AssetExchangeRoute, slippage _: BigRational,
        completion _: @escaping (SwapPoolTradeLimitCheck) -> Void
    ) {}
    func requestValidatingIntermediateED(
        for _: [AssetExchangeMetaOperationProtocol], netFlow _: AssetExchangeCommissionNetFlow,
        slippage _: BigRational, direction _: AssetConversion.Direction, completion _: @escaping SwapInterEDCheckClosure
    ) {}
}
