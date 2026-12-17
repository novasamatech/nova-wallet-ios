import XCTest
@testable import novawallet
import Operation_iOS

final class AssetExchangeQuoteFailureKindTests: XCTestCase {
    func testAssetHubQuoteFailureCannotFill() {
        XCTAssertEqual(kind(of: AssetConversionOperationError.quoteCalcFailed), .cannotFill)
    }

    func testOmnipoolFailuresCannotFill() {
        XCTAssertEqual(kind(of: AssetConversionOperationError.tradeDisabled), .cannotFill)
        XCTAssertEqual(kind(of: HydraOmnipoolApiError.runtimeError("out given in calc failed")), .cannotFill)
    }

    func testXYKFailureCannotFill() {
        XCTAssertEqual(kind(of: HydraXYKSwapApiError.runtimeError("given in calc out failed")), .cannotFill)
    }

    func testStableswapFailuresCannotFill() {
        XCTAssertEqual(kind(of: AssetConversionOperationError.quoteCalcFailed), .cannotFill)
        XCTAssertEqual(kind(of: HydraStableswapApiError.runtimeError("out given in asset broken result")), .cannotFill)
    }

    func testAaveFailureCannotFill() {
        XCTAssertEqual(kind(of: AssetConversionOperationError.quoteCalcFailed), .cannotFill)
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
