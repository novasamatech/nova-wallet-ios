import XCTest
import BigInt
@testable import novawallet

final class FeeTokenOfferTests: XCTestCase {
    private let chain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 42, hasStaking: true)
    private let stash = AccountGenerator.generateMetaAccount()
    private let controller = AccountGenerator.generateMetaAccount()
    private let dispatchInfo = RuntimeDispatchInfo(fee: "15", weight: .one)

    func testGetRequiresTheControllerWhoseFeeWasEstimated() throws {
        // given
        let asset = try XCTUnwrap(chain.utilityChainAsset())
        let account = try controller.fetchOrError(for: chain.accountRequest())
        let fee = try XCTUnwrap(ExtrinsicFee(dispatchInfo: dispatchInfo, sender: .current(account)))
        var openings = 0

        // when
        let offer = FeeTokenOffer(
            chainAsset: asset,
            payerAccountId: fee.payerAccountId,
            selectedWallet: { self.controller },
            handler: { openings += 1 }
        )
        offer?.handler()

        // then
        XCTAssertNil(fee.payer)
        XCTAssertEqual(fee.amountForCurrentAccount, 15)
        XCTAssertEqual(offer?.symbol, asset.asset.symbol)
        XCTAssertEqual(openings, 1)
        XCTAssertNil(makeOffer(asset: asset, payer: fee.payerAccountId, wallet: stash))
    }

    func testWalletChangeBeforeTapDoesNotOpenFunding() throws {
        // given
        let asset = try XCTUnwrap(chain.utilityChainAsset())
        var selectedWallet: MetaAccountModel? = controller
        let offer = try XCTUnwrap(FeeTokenOffer(
            chainAsset: asset,
            payerAccountId: controller.substrateAccountId,
            selectedWallet: { selectedWallet },
            handler: { XCTFail("Funding opened for a different or missing wallet") }
        ))

        // when
        selectedWallet = stash
        offer.handler()
        selectedWallet = nil
        offer.handler()
    }

    func testControllerChangesInvalidateCachedEstimatesAndVisibleAlerts() throws {
        let asset = try XCTUnwrap(chain.utilityChainAsset())
        let first = try stash.fetchOrError(for: chain.accountRequest())
        let second = try controller.fetchOrError(for: chain.accountRequest())
        let firstFee = try XCTUnwrap(ExtrinsicFee(dispatchInfo: dispatchInfo, sender: .current(first)))
        let secondFee = try XCTUnwrap(ExtrinsicFee(dispatchInfo: dispatchInfo, sender: .current(second)))
        var current: AccountId? = first.accountId
        var openings = 0

        func offer(for fee: ExtrinsicFeeProtocol) -> FeeTokenOffer? {
            FeeTokenOffer(
                chainAsset: asset,
                payerAccountId: fee.payerAccountId,
                origin: (fee.originAccountId, { current }),
                selectedWallet: { self.stash },
                handler: { openings += 1 }
            )
        }

        // The selected stash initially controls itself.
        let original = try XCTUnwrap(offer(for: firstFee))
        current = second.accountId
        original.handler()
        XCTAssertEqual(openings, 0)
        XCTAssertNil(offer(for: firstFee))
        XCTAssertNil(offer(for: secondFee))

        current = first.accountId
        let restored = try XCTUnwrap(offer(for: firstFee))
        restored.handler()
        XCTAssertEqual(openings, 1)

        current = nil
        restored.handler()
        XCTAssertEqual(openings, 1)
        XCTAssertNil(offer(for: firstFee))
    }

    func testReturningControllerCanUseRetainedFeeOnlyAfterFreshBalance() throws {
        let first = try XCTUnwrap(stash.substrateAccountId)
        let second = try XCTUnwrap(controller.substrateAccountId)
        var state = StakingControllerFeeState()
        state.controllerId = first
        state.feeOrigin = first
        XCTAssertTrue(state.receiveBalance(.success(nil), for: first))
        XCTAssertEqual(state.fundingOrigin, first)

        state.controllerId = nil
        XCTAssertNil(state.fundingOrigin)
        state.controllerId = first
        XCTAssertNil(state.fundingOrigin)
        XCTAssertTrue(state.receiveBalance(.success(nil), for: first))
        XCTAssertEqual(state.fundingOrigin, first)

        state.controllerId = second
        XCTAssertTrue(state.receiveBalance(.success(nil), for: second))
        XCTAssertNil(state.fundingOrigin)
        state.controllerId = first
        XCTAssertNil(state.fundingOrigin)
        XCTAssertTrue(state.receiveBalance(.success(nil), for: first))
        XCTAssertEqual(state.fundingOrigin, first)
    }

    func testControllerFundingWaitsForCurrentFeeAndBalance() throws {
        let first = try XCTUnwrap(stash.substrateAccountId)
        let second = try XCTUnwrap(controller.substrateAccountId)
        let asset = try XCTUnwrap(chain.utilityChainAsset())
        let zero = AssetBalance.createZero(for: asset.chainAssetId, accountId: second)
        var state = StakingControllerFeeState(clearsFeeOnControllerChange: true)
        state.controllerId = first
        state.feeOrigin = first
        XCTAssertTrue(state.receiveBalance(.success(nil), for: first))
        XCTAssertEqual(state.fundingOrigin, first)

        // A cached estimate can arrive before the first balance for the new controller.
        state.controllerId = second
        XCTAssertNil(state.feeOrigin)
        state.feeOrigin = second
        XCTAssertNil(state.fundingOrigin)
        XCTAssertFalse(state.receiveBalance(.success(nil), for: first))
        XCTAssertNil(state.fundingOrigin)
        XCTAssertTrue(state.receiveBalance(.success(zero), for: second))
        XCTAssertEqual(state.fundingOrigin, second)

        let offer = try XCTUnwrap(FeeTokenOffer(
            chainAsset: asset,
            payerAccountId: second,
            origin: (second, { state.fundingOrigin }),
            selectedWallet: { self.controller },
            handler: { XCTFail("Funding opened without a current balance") }
        ))
        XCTAssertTrue(state.receiveBalance(.failure(ChainAccountFetchingError.accountNotExists), for: second))
        XCTAssertNil(state.fundingOrigin)
        offer.handler()

        // In the opposite order, the balance alone must not revive the previous fee.
        state.controllerId = first
        XCTAssertTrue(state.receiveBalance(.success(nil), for: first))
        XCTAssertNil(state.fundingOrigin)
        state.feeOrigin = second
        XCTAssertNil(state.fundingOrigin)
        state.feeOrigin = first
        XCTAssertEqual(state.fundingOrigin, first)
        state.feeOrigin = nil
        XCTAssertNil(state.fundingOrigin)
    }

    func testUnknownPayerOrMissingChainAccountDoesNotOfferGet() throws {
        let asset = try XCTUnwrap(chain.utilityChainAsset())
        let evm = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 42, isEthereumBased: true)
        let evmAsset = try XCTUnwrap(evm.utilityChainAsset())
        let substrateOnly = AccountGenerator.createWatchOnly(for: try XCTUnwrap(stash.substrateAccountId))

        XCTAssertNil(makeOffer(asset: asset, payer: nil, wallet: controller))
        XCTAssertNil(makeOffer(asset: asset, payer: controller.substrateAccountId, wallet: nil))
        XCTAssertNil(makeOffer(asset: asset, payer: nil, wallet: nil))
        XCTAssertNil(makeOffer(asset: evmAsset, payer: controller.ethereumAddress, wallet: substrateOnly))
        XCTAssertNotNil(makeOffer(asset: evmAsset, payer: controller.ethereumAddress, wallet: controller))
    }

    func testUsesChainSpecificAccountInsteadOfUniversalAccount() throws {
        let asset = try XCTUnwrap(chain.utilityChainAsset())
        let chainAccount = AccountGenerator.generateChainAccount(with: chain.chainId)
        let wallet = AccountGenerator.generateMetaAccount(with: [chainAccount])

        XCTAssertNil(makeOffer(asset: asset, payer: wallet.substrateAccountId, wallet: wallet))
        XCTAssertNotNil(makeOffer(asset: asset, payer: chainAccount.accountId, wallet: wallet))
    }

    func testDelegateAndOriginHaveDistinctOffersAndDelegateRequiresCurrentOrigin() throws {
        let asset = try XCTUnwrap(chain.utilityChainAsset())
        let fee = try delegatedFee(delegate: controller)

        XCTAssertNil(fee.amountForCurrentAccount)
        XCTAssertEqual(fee.payerAccountId, controller.substrateAccountId)
        XCTAssertNil(makeOffer(asset: asset, payer: fee.payerAccountId, wallet: stash))
        XCTAssertNotNil(makeOffer(asset: asset, payer: fee.payerAccountId, wallet: controller))
        XCTAssertEqual(fee.originAccountId, stash.substrateAccountId)
        XCTAssertNotNil(makeOffer(asset: asset, payer: fee.originAccountId, wallet: stash))

        func delegateOffer(currentOrigin: AccountId?) -> FeeTokenOffer? {
            FeeTokenOffer(
                chainAsset: asset,
                payerAccountId: fee.payerAccountId,
                origin: (fee.originAccountId, { currentOrigin }),
                selectedWallet: { self.controller },
                handler: {}
            )
        }

        XCTAssertNotNil(delegateOffer(currentOrigin: stash.substrateAccountId))
        XCTAssertNil(delegateOffer(currentOrigin: controller.substrateAccountId))
    }

    func testUnresolvedDelegateCannotFallBackToStash() throws {
        let fee = try delegatedFee(delegate: nil)

        XCTAssertNotNil(fee.payer)
        XCTAssertNil(fee.amountForCurrentAccount)
        XCTAssertNil(fee.payerAccountId)
        XCTAssertNil(fee.originAccountId)
    }

    func testCombinedFeesRequireOneResolvedPayerAndPreserveTotals() throws {
        let first = ExtrinsicFee(
            amount: 8,
            displayAmount: 5,
            payer: nil,
            originAccountId: stash.substrateAccountId,
            weight: .one
        )
        let other = ExtrinsicFee(amount: 9, payer: nil, originAccountId: controller.substrateAccountId, weight: .one)
        let split = try totalFee([first, first])
        let gift = try AccumulatedFeeBuilder(fees: [first, first]).build()

        XCTAssertEqual(split.amount, 16)
        XCTAssertEqual(split.weight, .one + .one)
        XCTAssertEqual(split.payerAccountId, stash.substrateAccountId)
        XCTAssertEqual(gift.amount, 16)
        XCTAssertEqual(gift.displayAmount, 10)
        XCTAssertEqual(gift.payerAccountId, stash.substrateAccountId)
        XCTAssertNil(try totalFee([first, other]).payerAccountId)
        XCTAssertNil(try totalFee([first, ExtrinsicFee.zero()]).payerAccountId)
        XCTAssertNil(try AccumulatedFeeBuilder(fees: [first, other]).build().payerAccountId)

        let delegated = try delegatedFee(delegate: controller)
        XCTAssertEqual(first.originAccountId, delegated.originAccountId)
        XCTAssertNil(try totalFee([first, delegated]).payerAccountId)
        XCTAssertThrowsError(try AccumulatedFeeBuilder(fees: [first, delegated]).build()) { error in
            XCTAssertEqual(error as? AccumulatedFeeBuilderErrors, .payerDiffers)
        }
    }

    func testSplitFeeKeepsDelegateAndPropagatesFailure() throws {
        let delegated = try delegatedFee(delegate: controller)
        let split = try totalFee([delegated, delegated])

        XCTAssertEqual(split.payer, delegated.payer)
        XCTAssertEqual(split.payerAccountId, controller.substrateAccountId)
        XCTAssertNil(split.amountForCurrentAccount)

        let failed = FeeIndexedExtrinsicResult(builderClosure: nil, results: [
            .init(index: 0, result: .success(delegated)),
            .init(index: 1, result: .failure(ChainAccountFetchingError.accountNotExists))
        ])
        XCTAssertThrowsError(try failed.convertToTotalFee().get())
    }

    private func makeOffer(asset: ChainAsset, payer: AccountId?, wallet: MetaAccountModel?) -> FeeTokenOffer? {
        FeeTokenOffer(chainAsset: asset, payerAccountId: payer, selectedWallet: { wallet }, handler: {})
    }

    private func delegatedFee(delegate: MetaAccountModel?) throws -> ExtrinsicFee {
        let request = chain.accountRequest()
        let resolution = ExtrinsicSenderResolution.ResolvedDelegate(
            delegateAccount: delegate?.fetchMetaChainAccount(for: request),
            delegatedAccount: try stash.fetchOrError(for: request),
            paths: [:],
            allWallets: [],
            chain: chain,
            failures: []
        )

        return try XCTUnwrap(ExtrinsicFee(dispatchInfo: dispatchInfo, sender: .delegate(resolution)))
    }

    private func totalFee(_ fees: [ExtrinsicFeeProtocol]) throws -> ExtrinsicFeeProtocol {
        try FeeIndexedExtrinsicResult(
            builderClosure: nil,
            results: fees.enumerated().map { .init(index: $0.offset, result: .success($0.element)) }
        ).convertToTotalFee().get()
    }
}
