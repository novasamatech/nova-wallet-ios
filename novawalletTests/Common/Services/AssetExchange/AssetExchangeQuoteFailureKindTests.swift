import XCTest
@testable import novawallet
import Operation_iOS

final class AssetExchangeQuoteFailureKindTests: XCTestCase {
    func testKnownLiquidityFailuresCannotFill() {
        let errors: [Error] = [
            AssetConversionOperationError.quoteCalcFailed,
            AssetConversionOperationError.tradeDisabled,
            HydraOmnipoolApiError.runtimeError("out given in calc failed"),
            HydraXYKSwapApiError.runtimeError("given in calc out failed"),
            HydraStableswapApiError.runtimeError("out given in asset broken result")
        ]

        for error in errors {
            XCTAssertEqual(kind(of: error), .cannotFill, "\(error)")
        }
    }

    func testUnlistedFailuresAreNotReached() {
        XCTAssertEqual(kind(of: URLError(.timedOut)), .notReached)
        XCTAssertEqual(kind(of: AssetConversionOperationError.runtimeError("undefined balance type")), .notReached)
        XCTAssertEqual(kind(of: CommonError.dataCorruption), .notReached)
        XCTAssertEqual(kind(of: BaseOperationError.parentOperationCancelled), .notReached)
    }
}

private extension AssetExchangeQuoteFailureKindTests {
    func kind(of error: Error) -> AssetExchangeQuoteFailureKind {
        AssetExchangeQuoteFailureKind(error: error)
    }
}
