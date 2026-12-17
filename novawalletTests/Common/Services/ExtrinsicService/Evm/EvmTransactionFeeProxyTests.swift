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

    func testInvalidatingRequotesTheSameInputInBothDirections() {
        XCTAssertEqual(dynamic.fee, legacy.fee)
        estimate("max")
        service.requests[0](.success(legacy))
        estimate("max")
        XCTAssertEqual(service.requests.count, 1)
        XCTAssertEqual(received, [legacy.reserve, legacy.reserve])

        proxy.invalidate()
        estimate("max")
        service.requests[1](.success(dynamic))

        proxy.invalidate()
        estimate("max")
        service.requests[2](.success(legacy))
        XCTAssertEqual(received, [legacy.reserve, legacy.reserve, dynamic.reserve, legacy.reserve])
    }

    func testLateResultsAreIgnoredEvenWhenTheInputIsReused() {
        estimate("max")
        estimate("half")
        estimate("max")
        estimate("max")
        XCTAssertEqual(service.requests.count, 3)

        service.requests[2](.success(dynamic))
        service.requests[1](.failure(CommonError.dataCorruption))
        service.requests[0](.success(legacy))
        estimate("max")

        XCTAssertEqual(received, [dynamic.reserve, dynamic.reserve])
    }

    func testInvalidatingIgnoresBothStagesOfTheOldGiftQuote() {
        estimate("claim")
        service.requests[0](.success(legacy))
        estimate("create")
        proxy.invalidate()

        estimate("claim")
        service.requests[2](.success(dynamic))
        estimate("create")
        service.requests[1](.success(legacy))
        service.requests[3](.success(dynamic))

        XCTAssertEqual(received, [legacy.reserve, dynamic.reserve, dynamic.reserve])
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
