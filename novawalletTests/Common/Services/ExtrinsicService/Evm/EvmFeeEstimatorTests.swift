import BigInt
@testable import novawallet
import Operation_iOS
import XCTest

final class EvmFeeEstimatorTests: XCTestCase {
    func testDynamicSuccessDoesNotRequestLegacyPrice() throws {
        let provider = Provider()
        provider.legacyPrice = 0

        let fee = try estimate(provider).get()

        XCTAssertEqual(provider.legacyCalls, 0)
        XCTAssertEqual(provider.dynamicCalls, 1)
        XCTAssertEqual(fee.fee, 231_000_000_000_000)
        XCTAssertEqual(fee.reserve, 441_000_000_000_000)
    }

    func testDynamicFailureFallsBackOnce() throws {
        let provider = Provider()
        provider.dynamicError = EvmGasPriceProviderError.unsupported

        let fee = try estimate(provider).get()

        XCTAssertEqual(provider.dynamicCalls, 1)
        XCTAssertEqual(provider.legacyCalls, 1)
        XCTAssertEqual(fee.reserve, 231_000_000_000_000)
        XCTAssertNil(fee.eip1559)
    }

    func testForcedLegacyBypassesDynamicProvider() throws {
        let provider = Provider()
        let fee = try estimate(provider, legacy: true).get()

        XCTAssertEqual(provider.dynamicCalls, 0)
        XCTAssertEqual(provider.legacyCalls, 1)
        XCTAssertEqual(fee.reserve, fee.fee)
        XCTAssertNil(fee.eip1559)
    }

    func testCancellationAndFailedGasDoNotTriggerFallback() {
        let provider = Provider()
        provider.dynamicError = BaseOperationError.parentOperationCancelled
        XCTAssertThrowsError(try estimate(provider).get())

        provider.dynamicError = EvmGasPriceProviderError.unsupported
        provider.gas = 0
        XCTAssertThrowsError(try estimate(provider).get())
        XCTAssertEqual(provider.legacyCalls, 0)

        provider.gas = 21000
        provider.legacyPrice = 0
        XCTAssertThrowsError(try estimate(provider).get())
        XCTAssertEqual(provider.legacyCalls, 1)
    }
}

private extension EvmFeeEstimatorTests {
    func estimate(_ provider: Provider, legacy: Bool = false) -> EvmFeeTransactionResult {
        let estimator = EvmFeeEstimator(
            gasLimitProvider: provider,
            dynamicProvider: legacy ? nil : provider,
            legacyProvider: provider,
            operationQueue: OperationQueue()
        )

        let transaction = EvmTransactionBuilder(address: "", chainId: "0x1").buildTransaction()
        let completed = expectation(description: "estimate")
        var output: EvmFeeTransactionResult = .failure(CommonError.noDataRetrieved)

        estimator.estimate(for: transaction, runningIn: .main) { result in
            output = result
            completed.fulfill()
        }

        wait(for: [completed], timeout: 2)
        return output
    }

    final class Provider: EvmGasLimitProviderProtocol, EvmEip1559PriceProviderProtocol, EvmGasPriceProviderProtocol {
        var dynamicCalls = 0
        var legacyCalls = 0
        var dynamicError: Error?
        var gas: BigUInt = 21000
        var legacyPrice: BigUInt = 11_000_000_000

        func getGasLimitWrapper(for _: EthereumTransaction) -> CompoundOperationWrapper<BigUInt> {
            .createWithResult(gas)
        }

        func getGasPriceWrapper() -> CompoundOperationWrapper<BigUInt> {
            legacyCalls += 1
            return .createWithResult(legacyPrice)
        }

        func getEip1559PriceWrapper() -> CompoundOperationWrapper<EvmEip1559Fee> {
            dynamicCalls += 1
            if let dynamicError {
                return .createWithError(dynamicError)
            }

            return .createWithResult(.nova(baseFee: 10_000_000_000, nodeTip: 1_000_000_000))
        }
    }
}
