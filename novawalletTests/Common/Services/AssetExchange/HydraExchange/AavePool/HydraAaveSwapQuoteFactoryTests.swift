import XCTest
@testable import novawallet
import BigInt

final class HydraAaveSwapQuoteFactoryTests: XCTestCase {
    private let reserve: HydraDx.AssetId = 22
    private let aToken: HydraDx.AssetId = 1003

    // MARK: - Sell

    func testSellATokenToReserveFailsWhenReserveHasNoLiquidity() {
        // given
        let pool = makePool(reserveLiquidity: 0, aTokenLiquidity: 11_000_000_000_000)

        // when
        let args = makeArgs(assetIn: aToken, assetOut: reserve, amount: 1_000_000, direction: .sell)

        // then
        assertQuoteCalcFailed(for: args, pool: pool)
    }

    func testSellReserveToATokenWithinATokenLiquiditySucceeds() throws {
        // given
        let pool = makePool(reserveLiquidity: 0, aTokenLiquidity: 11_000_000_000_000)

        // when
        let args = makeArgs(assetIn: reserve, assetOut: aToken, amount: 1_000_000, direction: .sell)
        let amount = try HydraAaveSwapQuoteFactory.calculateQuote(for: args, remoteState: pool)

        // then
        XCTAssertEqual(amount, 1_000_000)
    }

    func testSellSucceedsWhenAmountEqualsOutputLiquidity() throws {
        // given
        let pool = makePool(reserveLiquidity: 5_000_000, aTokenLiquidity: 0)

        // when
        let args = makeArgs(assetIn: aToken, assetOut: reserve, amount: 5_000_000, direction: .sell)
        let amount = try HydraAaveSwapQuoteFactory.calculateQuote(for: args, remoteState: pool)

        // then
        XCTAssertEqual(amount, 5_000_000)
    }

    func testSellReserveToATokenFailsWhenAmountExceedsATokenLiquidity() {
        // given
        let pool = makePool(reserveLiquidity: 11_000_000_000_000, aTokenLiquidity: 999_999)

        // when
        let args = makeArgs(assetIn: reserve, assetOut: aToken, amount: 1_000_000, direction: .sell)

        // then
        assertQuoteCalcFailed(for: args, pool: pool)
    }

    // MARK: - Buy

    func testBuyATokenToReserveFailsWhenReserveHasNoLiquidity() {
        // given
        let pool = makePool(reserveLiquidity: 0, aTokenLiquidity: 11_000_000_000_000)

        // when
        let args = makeArgs(assetIn: aToken, assetOut: reserve, amount: 1_000_000, direction: .buy)

        // then
        assertQuoteCalcFailed(for: args, pool: pool)
    }

    func testBuyReserveToATokenWithinATokenLiquiditySucceeds() throws {
        // given
        let pool = makePool(reserveLiquidity: 0, aTokenLiquidity: 11_000_000_000_000)

        // when
        let args = makeArgs(assetIn: reserve, assetOut: aToken, amount: 1_000_000, direction: .buy)
        let amount = try HydraAaveSwapQuoteFactory.calculateQuote(for: args, remoteState: pool)

        // then
        XCTAssertEqual(amount, 1_000_000)
    }

    func testBuyReserveToATokenFailsWhenAmountExceedsATokenLiquidity() {
        // given
        let pool = makePool(reserveLiquidity: 11_000_000_000_000, aTokenLiquidity: 999_999)

        // when
        let args = makeArgs(assetIn: reserve, assetOut: aToken, amount: 1_000_000, direction: .buy)

        // then
        assertQuoteCalcFailed(for: args, pool: pool)
    }

    // MARK: - Pool membership

    func testQuoteFailsWhenOutputAssetIsNotInPool() {
        // given
        let pool = makePool(reserveLiquidity: 11_000_000_000_000, aTokenLiquidity: 11_000_000_000_000)

        // when
        let args = makeArgs(assetIn: reserve, assetOut: 9999, amount: 1_000_000, direction: .sell)

        // then
        assertQuoteCalcFailed(for: args, pool: pool)
    }
}

private extension HydraAaveSwapQuoteFactoryTests {
    func makePool(reserveLiquidity: Balance, aTokenLiquidity: Balance) -> HydraAave.PoolData {
        HydraAave.PoolData(
            reserve: reserve,
            atoken: aToken,
            liqudityIn: reserveLiquidity,
            liqudityOut: aTokenLiquidity
        )
    }

    func makeArgs(
        assetIn: HydraDx.AssetId,
        assetOut: HydraDx.AssetId,
        amount: Balance,
        direction: AssetConversion.Direction
    ) -> HydraExchange.QuoteArgs {
        HydraExchange.QuoteArgs(assetIn: assetIn, assetOut: assetOut, amount: amount, direction: direction)
    }

    func assertQuoteCalcFailed(
        for args: HydraExchange.QuoteArgs,
        pool: HydraAave.PoolData,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(
            try HydraAaveSwapQuoteFactory.calculateQuote(for: args, remoteState: pool),
            file: file,
            line: line
        ) { error in
            guard case .quoteCalcFailed = error as? AssetConversionOperationError else {
                XCTFail("Unexpected error: \(error)", file: file, line: line)
                return
            }
        }
    }
}
