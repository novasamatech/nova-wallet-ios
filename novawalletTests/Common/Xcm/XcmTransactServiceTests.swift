import XCTest
import Cuckoo
@testable import novawallet
import Operation_iOS
import SubstrateSdk

final class XcmTransactServiceTests: XCTestCase {
    func testArrivalUsesMeasuredAmountUpToTheSentAmount() throws {
        XCTAssertEqual(try arrivalAmount(measured: 150), 100)
        XCTAssertEqual(try arrivalAmount(measured: 80), 80)
    }
}

private extension XcmTransactServiceTests {
    func arrivalAmount(measured: Balance) throws -> Balance {
        let origin = CommissionTestFixtures.chainAsset(0)
        let destination = CommissionTestFixtures.chainAsset(1)
        let request = createTransferRequest(from: origin, to: destination, amount: 100)

        let monitor = MockXcmDepositMonitoringServiceProtocol()
        stub(monitor) { stub in
            when(stub.useMonitoringWrapper()).thenReturn(.createWithResult(measured))
        }

        let service = XcmTransactService(
            chainRegistry: MockChainRegistryProtocol(),
            transferService: createSubmittingTransferService(),
            workingQueue: .global(),
            operationQueue: OperationQueue(),
            logger: Logger.shared,
            depositMonitorFactory: { _, _, _ in monitor }
        )

        let wrapper = service.transferAndWaitArrivalWrapper(
            request,
            destinationChainAsset: destination,
            signer: try DummySigner(cryptoType: .sr25519)
        ).arrivalWrapper

        OperationQueue().addOperations(wrapper.allOperations, waitUntilFinished: true)

        return try wrapper.targetOperation.extractNoCancellableResultData()
    }

    func createSubmittingTransferService() -> XcmTransferServiceProtocol {
        let sender = AccountGenerator.generateSubstrateChainAccountResponse(for: CommissionTestFixtures.chain.chainId)
        let submission = XcmSubmitExtrinsic(
            submittedModel: ExtrinsicSubmittedModel(
                txHash: Data(repeating: 7, count: 32).toHex(includePrefix: true),
                sender: .current(sender)
            ),
            callPath: CallCodingPath(moduleName: "XcmPallet", callName: "transfer_assets")
        )

        let transferService = MockXcmTransferServiceProtocol()
        stub(transferService) { stub in
            when(stub.submit(
                request: any(),
                signer: any(),
                runningIn: any(),
                completion: any()
            )).then { _, _, _, completion in
                completion(.success(submission))
            }
        }

        return transferService
    }

    func createTransferRequest(
        from origin: ChainAsset,
        to destination: ChainAsset,
        amount: Balance
    ) -> XcmTransferRequest {
        let metadata = XcmTransferMetadata(
            callType: .xcmpalletTransferAssets,
            reserve: .init(reserveId: origin.chain.chainId, path: .init(type: .relative, path: .null)),
            fee: .dynamic,
            paysDeliveryFee: false,
            supportsXcmExecute: false,
            usesTeleport: false
        )

        return XcmTransferRequest(
            unweighted: XcmUnweightedTransferRequest(
                origin: XcmTransferOrigin(chainAsset: origin, parachainId: nil),
                destination: XcmTransferDestination(
                    chainAsset: destination,
                    parachainId: nil,
                    accountId: AccountId(repeating: 2, count: 32)
                ),
                reserve: XcmTransferReserve(chain: origin.chain, parachainId: nil),
                metadata: metadata,
                amount: amount
            )
        )
    }
}
