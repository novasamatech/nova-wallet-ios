import XCTest
@testable import novawallet
import Foundation_iOS
import Operation_iOS

final class AssetListTotalTests: XCTestCase {
    private var valuation = AssetListHeaderValuation()
    private let currencyManager = CurrencyManagerStub()
    private let first = ChainModelGenerator.generateAssetWithId(0, priceId: "first", assetPresicion: 2)
    private let second = ChainModelGenerator.generateAssetWithId(1, priceId: "second", assetPresicion: 3)
    private lazy var firstChain = ChainModelGenerator.generateChain(assets: [first], addressPrefix: 42, hasCrowdloans: true)
    private lazy var secondChain = ChainModelGenerator.generateChain(assets: [second], addressPrefix: 42)
    private let failed: Result<Balance, Error> = .failure(CommonError.dataCorruption)

    private lazy var factory = AssetListViewModelFactory(
        priceAssetInfoFactory: PriceAssetInfoFactory(currencyManager: currencyManager),
        assetFormatterFactory: AssetBalanceFormatterFactory(),
        chainAssetViewModelFactory: ChainAssetViewModelFactory(),
        assetIconViewModelFactory: AssetIconViewModelFactory(),
        percentFormatter: NumberFormatter.signedPercent.localizableResource(),
        quantityFormatter: NumberFormatter.quantity.localizableResource(),
        nftDownloadService: NftFileDownloadService(
            cacheBasePath: NSTemporaryDirectory(),
            fileRepository: FileRepository(),
            fileDownloadFactory: FileDownloadOperationFactory(),
            operationQueue: OperationQueue()
        ),
        currencyManager: currencyManager
    )

    func testMissingAndInvalidQuotesDoNotInvalidatePricedHoldings() {
        let priced = AssetListAssetAccountInfo(asset: first, balance: 150, priceData: .amount(4))
        for quote: PriceData? in [nil, .zero(), .amount(-1)] {
            let other = AssetListAssetAccountInfo(asset: second, balance: 2000, priceData: quote)
            XCTAssertEqual(AssetListAssetAccountInfo.total(from: [other, priced]), 6)
            XCTAssertNil(AssetListAssetAccountInfo.total(from: [other]))
        }
    }

    func testHeaderWaitsForFirstQuoteThenKeepsAndUpdatesTotal() throws {
        XCTAssertTrue(header(prices: [:]).amount.isLoading)
        let initial = header(prices: [0: .amount(4), 1: .zero()], pool: .success(50))
        let partial = try XCTUnwrap(initial.amount.value)
        XCTAssertEqual(partial.originalContent.amount, formatted(6))
        XCTAssertEqual(initial.locksAmount?.originalContent, formatted(2))

        let missing = header(prices: [:], pool: .success(50), hidden: true)
        guard case .cached = missing.amount else { return XCTFail("Expected the last known total") }
        XCTAssertEqual(missing.amount.value?.originalContent.amount, partial.originalContent.amount)
        XCTAssertEqual(missing.amount.value?.privacyMode, .hidden)
        XCTAssertEqual(header(prices: nil, pool: .success(50)).amount.value?.originalContent.amount, partial.originalContent.amount)

        let recovered = header(prices: [0: .amount(4), 1: .amount(3)], pool: .success(50))
        XCTAssertEqual(recovered.amount.value?.originalContent.amount, formatted(12))
    }

    func testPermanentlyFailedSubscriptionDoesNotBlockFirstTotalOrLaterBalanceUpdates() {
        let prices: [AssetModel.Id: PriceData] = [0: .amount(4), 1: .amount(3)]
        let initial = header(prices: prices, balances: (.success(100), failed), pool: .success(50))
        XCTAssertEqual(initial.amount.value?.originalContent.amount, formatted(6))
        XCTAssertNil(initial.locksAmount)

        let updated = header(prices: prices, balances: (.success(200), failed), pool: .success(50))
        XCTAssertEqual(updated.amount.value?.originalContent.amount, formatted(10))
        XCTAssertNil(updated.locksAmount)
    }

    func testPermanentFailureAfterFirstTotalDoesNotFreezeOtherHoldings() {
        let initial = header(prices: [0: .amount(4), 1: .amount(3)])
        XCTAssertEqual(initial.amount.value?.originalContent.amount, formatted(10))

        let partial = header(prices: [0: .amount(4)], balances: (.success(100), failed))
        XCTAssertEqual(partial.amount.value?.originalContent.amount, formatted(4))
        let updated = header(prices: [0: .amount(8)], balances: (.success(100), failed))
        XCTAssertEqual(updated.amount.value?.originalContent.amount, formatted(8))
    }

    func testHeaderDoesNotReuseAnotherWalletOrCurrency() {
        let wallet = AccountGenerator.createWatchOnly(for: Data(repeating: 1, count: 32))
        let replacement = wallet.replacingChainAccount(AccountGenerator.generateChainAccount(with: firstChain.chainId))
        let result = AssetListBuilderResult(wallet: wallet, model: .init(), changeKind: .reload)
        valuation = .init(wallet: wallet)
        XCTAssertTrue(valuation.accepts(result))
        XCTAssertFalse(header(prices: [0: .amount(4)]).amount.isLoading)
        XCTAssertEqual(wallet.metaId, replacement.metaId)
        valuation = .init(wallet: replacement)
        XCTAssertFalse(valuation.accepts(result))
        XCTAssertTrue(header(prices: nil).amount.isLoading)
        valuation = .init(wallet: AccountGenerator.createWatchOnly(for: Data(repeating: 2, count: 32)))
        XCTAssertFalse(valuation.accepts(result))
        XCTAssertTrue(header(prices: nil).amount.isLoading)
        XCTAssertFalse(header(prices: [0: .amount(4)]).amount.isLoading)
        currencyManager.selectedCurrency = .init(
            id: 1, code: "EUR", name: "Euro", symbol: "€", category: .fiat, isPopular: true, coingeckoId: "eur"
        )
        currencyManager.availableCurrencies.append(currencyManager.selectedCurrency)
        XCTAssertTrue(header(prices: [0: .amount(4, currencyId: Currency.usd.id)]).amount.isLoading)
        XCTAssertTrue(header(prices: [:]).amount.isLoading)
    }

    func testFailedSubscriptionWithoutPriceIdDoesNotImplyZero() {
        let chain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 42)
        let id = ChainAssetId(chainId: chain.chainId, assetId: 0)
        let model = AssetListBuilderResult.Model(
            priceResult: .success([:]),
            balanceResults: [id: failed],
            allChains: [chain.chainId: chain]
        )
        XCTAssertTrue(render(model).amount.isLoading)
    }

    func testKnownZeroIsDistinctFromMissingPriceOrFailedBalance() {
        let prices: [AssetModel.Id: PriceData] = [0: .amount(4)]
        XCTAssertTrue(header(prices: prices, balances: (failed, failed)).amount.isLoading)
        XCTAssertTrue(header(prices: prices, balances: (.success(0), failed)).amount.isLoading)
        XCTAssertEqual(header(prices: prices).amount.value?.originalContent.amount, formatted(4))
        let unavailable = header(prices: prices, balances: (.success(0), failed))
        XCTAssertTrue(unavailable.amount.isLoading)
        let empty = header(prices: [:], balances: (.success(0), .success(0)))
        XCTAssertEqual(empty.amount.value?.originalContent.amount, formatted(0))
    }
}

private extension AssetListTotalTests {
    func formatted(_ amount: Decimal) -> String {
        factory.formattingCache.formatPrice(amount, info: .usd(), locale: Locale(identifier: "en_US"))
    }

    var firstId: ChainAssetId { .init(chainId: firstChain.chainId, assetId: first.assetId) }
    var secondId: ChainAssetId { .init(chainId: secondChain.chainId, assetId: second.assetId) }

    func external(_ amount: Balance) -> ExternalAssetBalance {
        ExternalAssetBalance(
            identifier: "pool", chainAssetId: firstId, accountId: Data(), amount: amount,
            type: .nominationPools, subtype: nil, param: nil
        )
    }

    func header(
        prices: [AssetModel.Id: PriceData]?,
        balances: (Result<Balance, Error>, Result<Balance, Error>) = (.success(100), .success(2000)),
        pool: Result<Balance, Error>? = .success(0),
        hidden: Bool = false
    ) -> AssetListHeaderViewModel {
        let quotes = prices?.map { ($0.key == first.assetId ? firstId : secondId, $0.value) }
        let model = AssetListBuilderResult.Model(
            priceResult: quotes.map { .success(Dictionary(uniqueKeysWithValues: $0)) },
            balanceResults: [firstId: balances.0, secondId: balances.1],
            allChains: [firstChain.chainId: firstChain, secondChain.chainId: secondChain],
            externalBalanceResult: pool.map { [firstId: $0.map { $0 > 0 ? [external($0)] : [] }] },
            locksResult: .success([]),
            holdsResult: .success([])
        )
        return render(model, hidden: hidden)
    }

    func render(_ model: AssetListBuilderResult.Model, hidden: Bool = false) -> AssetListHeaderViewModel {
        let currencyId = factory.selectedCurrencyId
        return factory.createHeaderViewModel(
            params: .init(
                title: "Test",
                wallet: .init(
                    identifier: "wallet", walletIdenticon: nil, walletType: .watchOnly,
                    walletConnectSessionsCount: 0, hasWalletsUpdates: false
                ),
                total: valuation.update(from: model, currencyId: currencyId, hasHiddenAssets: nil),
                locks: AssetListPresenterHelpers.headerLocks(from: model, currencyId: currencyId),
                hasSwaps: false, hasGifts: false
            ),
            genericParams: .init(locale: Locale(identifier: "en_US"), privacyModeEnabled: hidden)
        )
    }
}

extension AssetListTotalTests {
    func testHealthySideOfSameAssetRemainsLiveAcrossPermanentFailure() {
        let prices: [AssetModel.Id: PriceData] = [0: .amount(4)]
        for amount: Balance in [100, 200] {
            let account = header(prices: prices, balances: (.success(amount), failed), pool: failed)
            let pool = header(prices: prices, balances: (failed, failed), pool: .success(amount))
            XCTAssertEqual(account.amount.value?.originalContent.amount, formatted(amount == 100 ? 4 : 8))
            XCTAssertEqual(pool.amount.value?.originalContent.amount, account.amount.value?.originalContent.amount)
            XCTAssertNil(pool.locksAmount)
        }
        XCTAssertTrue(header(prices: prices, balances: (failed, failed)).amount.isLoading)
    }

    func testGroupUsesHealthySideAndDoesNotConvertFailureToZero() {
        func total(_ account: Result<Balance, Error>, _ pool: Result<Balance, Error>) -> Decimal? {
            let asset = AssetListAssetModel(
                chainAssetModel: .init(chain: firstChain, asset: first),
                balanceResult: account, balanceValue: nil, externalBalancesResult: pool, externalBalancesValue: nil
            )
            let info = AssetListPresenterHelpers.createAssetAccountInfo(
                from: asset, chain: firstChain, maybePrices: [firstId: .amount(4)]
            )
            return AssetListAssetAccountInfo.total(from: [info])
        }
        XCTAssertEqual(total(.success(100), failed), 4)
        XCTAssertEqual(total(failed, .success(50)), 2)
        XCTAssertNil(total(.success(0), failed))
        XCTAssertNil(total(failed, .success(0)))
    }

    func testFallbackUsesCurrentBalanceAndDropsSpentOrHiddenHoldings() {
        XCTAssertEqual(header(prices: [0: .amount(4)]).amount.value?.originalContent.amount, formatted(4))
        let reduced = header(prices: [:], balances: (.success(50), failed))
        XCTAssertEqual(reduced.amount.value?.originalContent.amount, formatted(2))
        XCTAssertEqual(header(prices: nil, balances: (failed, failed)).amount.value?.originalContent.amount, formatted(2))
        XCTAssertTrue(header(prices: [:], balances: (.success(0), .success(100))).amount.isLoading)
        XCTAssertTrue(header(prices: [:]).amount.isLoading)

        _ = header(prices: [0: .amount(4)])
        let hidden = AssetListBuilderResult.Model(
            priceResult: .success([firstId: .amount(4)]),
            balanceResults: [firstId: .success(100), secondId: .success(2000)],
            allChains: [secondChain.chainId: secondChain],
            externalBalanceResult: [firstId: .success([external(50)])]
        )
        XCTAssertTrue(render(hidden).amount.isLoading)
        XCTAssertTrue(header(prices: [:]).amount.isLoading)
    }

    func testFreshPartialReplacesAllOldContributorsBeforeNextOutage() {
        _ = header(prices: [0: .amount(4), 1: .amount(3)], pool: .success(50))
        let partial = header(prices: [0: .amount(4)], balances: (.success(100), failed), pool: failed)
        XCTAssertEqual(partial.amount.value?.originalContent.amount, formatted(4))
        let outage = header(prices: nil, balances: (failed, failed), pool: failed)
        XCTAssertEqual(outage.amount.value?.originalContent.amount, formatted(4))
    }

    func testZeroRequiresAllExpectedSourcesAndIsNeverCached() {
        let zero: Result<Balance, Error> = .success(0)
        XCTAssertTrue(render(.init()).amount.isLoading)
        XCTAssertTrue(render(.init(allChains: [secondChain.chainId: secondChain])).amount.isLoading)
        XCTAssertTrue(header(prices: [:], balances: (zero, zero), pool: nil).amount.isLoading)
        XCTAssertTrue(header(prices: [:], balances: (zero, zero), pool: failed).amount.isLoading)
        XCTAssertTrue(header(prices: nil, balances: (zero, zero)).amount.isLoading)
        XCTAssertEqual(header(prices: [:], balances: (zero, zero)).amount.value?.originalContent.amount, formatted(0))
        XCTAssertTrue(header(prices: [:]).amount.isLoading)
    }

    func testFallbackRequiresMatchingPrecisionAndPriceIdentity() {
        for asset in [
            ChainModelGenerator.generateAssetWithId(0, priceId: "other", assetPresicion: 2),
            ChainModelGenerator.generateAssetWithId(0, priceId: "first", assetPresicion: 3)
        ] {
            _ = header(prices: [0: .amount(4)])
            let chain = ChainModelGenerator.generateChain(
                assets: [asset], defaultChainId: firstChain.chainId, addressPrefix: 42
            )
            let updated = AssetListBuilderResult.Model(
                balanceResults: [firstId: .success(100)], allChains: [chain.chainId: chain]
            )
            XCTAssertTrue(render(updated).amount.isLoading)
        }
    }

    func testUnpricedLocksRemainAccessibleAndFailedPricedBalancesHideLocks() {
        func input(_ balance: Result<Balance, Error>) -> LocksViewInput? {
            let model = AssetListBuilderResult.Model(
                balanceResults: [firstId: balance], allChains: [firstChain.chainId: firstChain],
                externalBalanceResult: [firstId: .success([external(50)])],
                locksResult: .success([]), holdsResult: .success([])
            )
            return AssetListPresenterHelpers.lockInput(from: model, currencyId: factory.selectedCurrencyId)
        }
        XCTAssertNotNil(input(.success(100)))
        XCTAssertNil(input(failed))
    }

    func testShimmerBeforeLayoutAndLockVisibility() {
        let view = AssetListTotalBalanceView(frame: .zero)
        let count = view.subviews.count
        let loading = header(prices: nil, pool: .success(50))
        let loaded = header(prices: [0: .amount(4)])
        view.bind(viewModel: loading)
        XCTAssertFalse(view.locksView.isHidden)
        XCTAssertEqual(view.amountLabel.alpha, 0)
        view.bind(viewModel: loaded)
        XCTAssertEqual(view.amountLabel.alpha, 1)
        XCTAssertTrue(view.locksView.isHidden)
        view.bind(viewModel: loading)
        view.frame = CGRect(x: 0, y: 0, width: 360, height: 200)
        view.setNeedsLayout()
        view.layoutIfNeeded()
        XCTAssertGreaterThan(view.subviews.count, count)
        view.bind(viewModel: loaded)
        XCTAssertEqual(view.subviews.count, count)
        XCTAssertEqual(view.amountLabel.alpha, 1)
    }

    func testLocksPercentagesRequireAllNonzeroHoldingsToBePriced() {
        let locks = LocksBalanceViewModelFactory(
            priceAssetInfoFactory: PriceAssetInfoFactory(currencyManager: currencyManager),
            assetFormatterFactory: AssetBalanceFormatterFactory(), currencyManager: currencyManager
        )
        func format(_ prices: [ChainAssetId: PriceData], pool: Balance) -> FormattedBalance {
            let balance = AssetBalance(
                chainAssetId: secondId, accountId: Data(), freeInPlank: 2000, reservedInPlank: 0,
                frozenInPlank: 0, edCountMode: .basedOnFree, transferrableMode: .regular, blocked: false
            )
            let input = LocksViewInput(
                hasAllBalances: true, prices: prices, balances: [balance],
                chains: [firstChain.chainId: firstChain, secondChain.chainId: secondChain],
                locks: [], holds: [], externalBalances: [firstId: [external(pool)]]
            )
            return locks.formatBalance(input: input, locale: Locale(identifier: "en_US"))
        }
        let partial = format([secondId: .amount(3)], pool: 50)
        XCTAssertEqual(partial.total, formatted(6))
        XCTAssertNil(partial.percentageBase)
        XCTAssertNil(format([firstId: .amount(4), secondId: .zero()], pool: 50).percentageBase)
        XCTAssertEqual(format([secondId: .amount(3)], pool: 0).percentageBase, 6)
        XCTAssertEqual(format([firstId: .amount(4), secondId: .amount(3)], pool: 50).percentageBase, 8)
    }

    func testBuilderRetainsQuotesOnPriceErrorAndKeepsHealthySubscriptionLive() {
        let builder = AssetListBuilder { _ in }
        builder.applyWallet(AccountGenerator.createWatchOnly(for: Data(repeating: 1, count: 32)))
        builder.applyChainModelChanges([.insert(newItem: firstChain), .insert(newItem: secondChain)])
        builder.applyPriceChanges([secondId: .insert(newItem: .amount(3))])
        builder.applyBalances([firstId: .failure(CommonError.dataCorruption), secondId: .success(.init(total: 2000))])
        func amount() -> String? {
            let model = builder.workingQueue.sync {
                AssetListBuilderResult.Model(
                    priceResult: builder.priceResult, balanceResults: builder.balanceResults,
                    allChains: builder.allChains, externalBalanceResult: builder.externalBalancesResult
                )
            }
            return render(model).amount.value?.originalContent.amount
        }
        XCTAssertEqual(amount(), formatted(6))
        builder.applyPrice(error: CommonError.dataCorruption)
        builder.applyBalances([secondId: .success(.init(total: 3000))])
        XCTAssertEqual(amount(), formatted(9))
        builder.applyPriceChanges([secondId: .update(newItem: .zero())])
        XCTAssertEqual(amount(), formatted(9))
        builder.applyPriceChanges([secondId: .update(newItem: .amount(4))])
        XCTAssertEqual(amount(), formatted(12))
    }
}

extension AssetListTotalTests {
    func testHidingLastVisibleAssetResolvesToZeroOnlyAfterVisibilityIsKnown() {
        let model = AssetListBuilderResult.Model(
            priceResult: .success([firstId: .amount(4)]),
            balanceResults: [firstId: .success(100)]
        )
        let currency = factory.selectedCurrencyId
        XCTAssertTrue(valuation.update(from: model, currencyId: currency, hasHiddenAssets: nil).isLoading)
        _ = header(prices: [0: .amount(4)])
        let empty = valuation.update(from: model, currencyId: currency, hasHiddenAssets: true)
        XCTAssertEqual(empty.value, 0)
        XCTAssertTrue(header(prices: [:]).amount.isLoading)
    }

    func testRetainedQuoteCannotBecomeFallbackForRemappedAsset() {
        let currency = factory.selectedCurrencyId
        let oldId = PriceData.createIdentifier(for: "first", currencyId: currency)
        let newId = PriceData.createIdentifier(for: "new", currencyId: currency)
        let old = PriceData.amount(4, identifier: oldId, currencyId: currency)
        XCTAssertEqual(header(prices: [0: old]).amount.value?.originalContent.amount, formatted(4))
        let replacement = ChainModelGenerator.generateAssetWithId(0, priceId: "new", assetPresicion: 2)
        let chain = ChainModelGenerator.generateChain(
            assets: [replacement], defaultChainId: firstChain.chainId, addressPrefix: 42, hasCrowdloans: true
        )
        func model(_ price: PriceData) -> AssetListBuilderResult.Model {
            .init(
                priceResult: .success([firstId: price]), balanceResults: [firstId: .success(100)],
                allChains: [chain.chainId: chain], externalBalanceResult: [firstId: .success([external(50)])],
                locksResult: .success([]), holdsResult: .success([])
            )
        }
        XCTAssertTrue(render(model(old)).amount.isLoading)
        XCTAssertNil(AssetListPresenterHelpers.lockInput(from: model(old), currencyId: currency)?.prices[firstId])
        XCTAssertTrue(render(model(.zero(for: newId))).amount.isLoading)
        let recovered = render(model(.amount(2, identifier: newId)))
        XCTAssertEqual(recovered.amount.value?.originalContent.amount, formatted(3))
    }

    func testPoolArrivingBeforeAccountDoesNotImplyFullyLockedOrZeroAvailable() throws {
        let model = AssetListBuilderResult.Model(
            priceResult: .success([firstId: .amount(4)]), allChains: [firstChain.chainId: firstChain],
            externalBalanceResult: [firstId: .success([external(50)])],
            locksResult: .success([]), holdsResult: .success([])
        )
        XCTAssertEqual(render(model).amount.value?.originalContent.amount, formatted(2))
        let input = try XCTUnwrap(AssetListPresenterHelpers.lockInput(from: model, currencyId: factory.selectedCurrencyId))
        let locks = LocksBalanceViewModelFactory(
            priceAssetInfoFactory: PriceAssetInfoFactory(currencyManager: currencyManager),
            assetFormatterFactory: AssetBalanceFormatterFactory(), currencyManager: currencyManager
        )
        let display = locks.formatBalance(input: input, locale: Locale(identifier: "en_US"))
        XCTAssertNil(display.percentageBase)
        XCTAssertNil(display.transferrablePrice)
        XCTAssertEqual(display.locksPrice, 2)
    }
}
