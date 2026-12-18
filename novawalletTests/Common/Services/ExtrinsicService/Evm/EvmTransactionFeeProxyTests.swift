import BigInt
@testable import novawallet
import Operation_iOS
import XCTest

final class EvmTransactionFeeProxyTests: XCTestCase {
    private let proxy = EvmTransactionFeeProxy()
    private let service = FeeService()
    private let legacy = EvmFeeModel(gasLimit: 21000, gasPrice: 11_000_000_000)
    private let dynamic = EvmFeeModel(
        gasLimit: 21000,
        eip1559: .nova(baseFee: 10_000_000_000, nodeTip: 1_000_000_000)
    )

    private var received: [BigUInt] = []

    func testInvalidatingDropsInFlightCreateAndRequotesCachedClaim() throws {
        XCTAssertEqual(dynamic.fee, legacy.fee)
        estimate("claim")
        let claim = try XCTUnwrap(service.requests[safe: 0])
        claim(.success(legacy))
        estimate("claim")
        XCTAssertEqual(service.requests.count, 1)
        XCTAssertEqual(received, [legacy.reserve, legacy.reserve])

        estimate("create")
        let create = try XCTUnwrap(service.requests[safe: 1])
        proxy.invalidate()
        create(.success(legacy))
        XCTAssertEqual(received, [legacy.reserve, legacy.reserve], "Invalidated create delivered a quote")

        estimate("claim")
        let refreshedClaim = try XCTUnwrap(service.requests[safe: 2])
        refreshedClaim(.success(dynamic))
        XCTAssertEqual(received, [legacy.reserve, legacy.reserve, dynamic.reserve])

        proxy.invalidate()
        estimate("claim")
        XCTAssertEqual(service.requests.count, 4, "Idle invalidation must discard the refreshed claim")
    }

    func testLateResultsAreIgnoredEvenWhenTheInputIsReused() throws {
        estimate("max")
        let firstMax = try XCTUnwrap(service.requests[safe: 0])
        estimate("half")
        let half = try XCTUnwrap(service.requests[safe: 1])
        estimate("max")
        let currentMax = try XCTUnwrap(service.requests[safe: 2])
        estimate("max")
        XCTAssertEqual(service.requests.count, 3)

        firstMax(.success(legacy))
        XCTAssertTrue(received.isEmpty, "A stale max quote arrived while the new max was loading")

        currentMax(.success(dynamic))
        half(.failure(CommonError.dataCorruption))
        estimate("max")

        XCTAssertEqual(received, [dynamic.reserve, dynamic.reserve])
    }

    private func estimate(_ key: String) {
        proxy.delegate = self
        proxy.estimateFee(using: service, reuseIdentifier: key) { $0 }
    }
}

extension EvmTransactionFeeProxyTests: EvmTransactionFeeProxyDelegate {
    func didReceiveFee(result: Result<EvmFeeModel, Error>, for _: TransactionFeeId) {
        switch result {
        case let .success(model):
            received.append(model.reserve)
        case .failure:
            XCTFail("Unexpected estimate failure")
        }
    }
}

private final class FeeService: EvmTransactionServiceProtocol {
    var requests: [EvmEstimateFeeClosure] = []

    func estimateFee(
        _: @escaping EvmTransactionBuilderClosure,
        runningIn _: DispatchQueue,
        completion: @escaping EvmEstimateFeeClosure
    ) {
        requests.append(completion)
    }

    func submit(
        _: @escaping EvmTransactionBuilderClosure,
        price _: EvmTransactionPrice,
        signer _: SigningWrapperProtocol,
        runningIn _: DispatchQueue,
        completion _: @escaping EvmTransactionSubmitClosure
    ) {
        XCTFail("Unexpected submission")
    }

    func createSubmissionWrapper(
        _: @escaping EvmTransactionBuilderClosure,
        price _: EvmTransactionPrice,
        signer _: SigningWrapperProtocol
    ) -> CompoundOperationWrapper<EvmSubmittedTransaction> {
        .createWithError(CommonError.dataCorruption)
    }

    func sign(
        _: @escaping EvmTransactionBuilderClosure,
        price _: EvmTransactionPrice,
        signer _: SigningWrapperProtocol,
        runningIn _: DispatchQueue,
        completion _: @escaping EvmTransactionSignClosure
    ) {
        XCTFail("Unexpected signing")
    }
}
