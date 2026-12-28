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
        let claim = try request("claim")
        claim(.success(legacy))
        estimate("claim")
        XCTAssertEqual(service.requests.count, 1)
        XCTAssertEqual(received, [legacy.reserve, legacy.reserve])

        let create = try request("create")
        proxy.invalidate()
        create(.success(legacy))
        XCTAssertEqual(received, [legacy.reserve, legacy.reserve], "Invalidated create delivered a quote")

        let refreshedClaim = try request("claim")
        refreshedClaim(.success(dynamic))
        XCTAssertEqual(received, [legacy.reserve, legacy.reserve, dynamic.reserve])

        proxy.invalidate()
        let finalClaim = try request("claim")
        XCTAssertEqual(service.requests.count, 4, "Idle invalidation must discard the refreshed claim")
        finalClaim(.success(legacy))
        XCTAssertEqual(received, [legacy.reserve, legacy.reserve, dynamic.reserve, legacy.reserve])
    }

    func testLateResultsAreIgnoredEvenWhenTheInputIsReused() throws {
        let firstMax = try request("max")
        let firstHalf = try request("half")
        let secondMax = try request("max")
        let secondHalf = try request("half")
        let currentMax = try request("max")
        estimate("max")
        XCTAssertEqual(service.requests.count, 5, "Repeated active max should share the request")

        secondMax(.success(legacy))
        firstHalf(.failure(CommonError.dataCorruption))
        XCTAssertTrue(received.isEmpty, "A stale max quote arrived while the new max was loading")

        currentMax(.success(dynamic))
        secondHalf(.failure(CommonError.dataCorruption))
        firstMax(.success(legacy))
        XCTAssertEqual(received, [dynamic.reserve], "A late response replaced the current max quote")

        estimate("max")
        XCTAssertEqual(received, [dynamic.reserve, dynamic.reserve])
    }

    private func request(_ key: String) throws -> EvmEstimateFeeClosure {
        let index = service.requests.count
        estimate(key)
        return try XCTUnwrap(service.requests[safe: index], "Missing request \(index + 1) for \(key)")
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
        signer _: SigningWrapperProtocol,
        submissionGuard _: TransactionSubmissionGuard?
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
