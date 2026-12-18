import BigInt
@testable import novawallet
import Operation_iOS
import SubstrateSdk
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
        XCTAssertEqual(fee.fee, 231_000_000_000_000)
        XCTAssertEqual(fee.reserve, 231_000_000_000_000)
        XCTAssertNil(fee.eip1559)

        let zeroPrice = Provider()
        zeroPrice.dynamicError = EvmGasPriceProviderError.unsupported
        zeroPrice.legacyPrice = 0

        XCTAssertThrowsError(try estimate(zeroPrice).get()) { error in
            guard case CommonError.dataCorruption = error else {
                return XCTFail("Unexpected zero-price fallback error \(error)")
            }
        }
        XCTAssertEqual(zeroPrice.dynamicCalls, 1)
        XCTAssertEqual(zeroPrice.legacyCalls, 1)
    }

    func testForcedLegacyBypassesDynamicProvider() throws {
        let additional = try JSONDecoder().decode(JSON.self, from: Data(#"{"evm":{"txType":"legacy"}}"#.utf8))
        let forcedProvider = Provider()
        let defaultProvider = Provider()
        forcedProvider.legacyPrice = 20_000_000_000
        defaultProvider.legacyPrice = 20_000_000_000

        let forced = try estimate(forcedProvider, additional: additional).get()
        let automatic = try estimate(defaultProvider).get()

        XCTAssertEqual(forcedProvider.dynamicCalls, 0)
        XCTAssertEqual(forcedProvider.legacyCalls, 1)
        XCTAssertEqual(forced.fee, 420_000_000_000_000)
        XCTAssertEqual(forced.reserve, 420_000_000_000_000)
        XCTAssertNil(forced.eip1559)
        guard case let .legacy(price) = forced.transactionPrice.pricing else {
            return XCTFail("Expected legacy pricing on a legacy-only chain")
        }
        XCTAssertEqual(price, 20_000_000_000)

        XCTAssertEqual(defaultProvider.dynamicCalls, 1)
        XCTAssertEqual(defaultProvider.legacyCalls, 0)
        XCTAssertEqual(automatic.fee, 231_000_000_000_000)
        XCTAssertEqual(automatic.reserve, 441_000_000_000_000)
    }

    func testCancellationAndFailedGasDoNotTriggerFallback() {
        let provider = Provider()
        provider.dynamicError = BaseOperationError.parentOperationCancelled
        XCTAssertThrowsError(try estimate(provider).get()) { error in
            guard case BaseOperationError.parentOperationCancelled = error else {
                return XCTFail("Expected cancellation, got \(error)")
            }
        }
        XCTAssertEqual(provider.legacyCalls, 0)

        provider.dynamicError = EvmGasPriceProviderError.unsupported
        provider.gas = 0
        XCTAssertThrowsError(try estimate(provider).get()) { error in
            guard case CommonError.dataCorruption = error else {
                return XCTFail("Unexpected zero-gas error \(error)")
            }
        }
        XCTAssertEqual(provider.legacyCalls, 0)
    }
}

private extension EvmFeeEstimatorTests {
    func estimate(_ provider: Provider, additional: JSON? = nil) -> EvmFeeTransactionResult {
        let chain = ChainModelGenerator.generateChain(
            assets: [],
            addressPrefix: 1,
            isEthereumBased: true,
            additional: additional
        )
        let service = EvmTransactionService(
            accountId: Data(repeating: 1, count: 20),
            operationFactory: EvmWebSocketOperationFactory(connection: TestJSONRPCEngine()),
            maxPriorityGasPriceProvider: provider,
            defaultGasPriceProvider: provider,
            gasLimitProvider: provider,
            nonceProvider: EvmConstantNonceProvider(value: 0),
            chain: chain,
            operationQueue: OperationQueue()
        )

        let completed = expectation(description: "estimate")
        var output: EvmFeeTransactionResult = .failure(CommonError.noDataRetrieved)

        service.estimateFee({ $0 }, runningIn: .main) { result in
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
