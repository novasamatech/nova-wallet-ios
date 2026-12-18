import Foundation
import Operation_iOS
import SubstrateSdk

struct XcmTransferArrivalWrapper {
    let submissionOperation: BaseOperation<XcmSubmitExtrinsic>
    let arrivalWrapper: CompoundOperationWrapper<Balance>
}

protocol XcmTransactServiceProtocol {
    func transferAndWaitArrivalWrapper(
        _ transferRequest: XcmTransferRequest,
        destinationChainAsset: ChainAsset,
        signer: SigningWrapperProtocol
    ) -> XcmTransferArrivalWrapper

    func submitTransferWrapper(
        _ transferRequest: XcmTransferRequest,
        signer: SigningWrapperProtocol
    ) -> CompoundOperationWrapper<ExtrinsicSubmittedModel>
}

final class XcmTransactService {
    typealias DepositMonitorFactory = (AccountId, ChainAsset, XcmTransactService) -> XcmDepositMonitoringServiceProtocol

    let chainRegistry: ChainRegistryProtocol
    let transferService: XcmTransferServiceProtocol
    let workingQueue: DispatchQueue
    let operationQueue: OperationQueue
    let logger: LoggerProtocol
    let depositMonitorFactory: DepositMonitorFactory

    init(
        chainRegistry: ChainRegistryProtocol,
        transferService: XcmTransferServiceProtocol,
        workingQueue: DispatchQueue,
        operationQueue: OperationQueue,
        logger: LoggerProtocol,
        depositMonitorFactory: @escaping DepositMonitorFactory = XcmTransactService.createDepositMonitor
    ) {
        self.chainRegistry = chainRegistry
        self.transferService = transferService
        self.workingQueue = workingQueue
        self.operationQueue = operationQueue
        self.logger = logger
        self.depositMonitorFactory = depositMonitorFactory
    }

    static func createDepositMonitor(
        for accountId: AccountId,
        chainAsset: ChainAsset,
        service: XcmTransactService
    ) -> XcmDepositMonitoringServiceProtocol {
        XcmDepositMonitoringService(
            accountId: accountId,
            chainAsset: chainAsset,
            chainRegistry: service.chainRegistry,
            operationQueue: service.operationQueue,
            workingQueue: service.workingQueue,
            logger: service.logger
        )
    }
}

extension XcmTransactService: XcmTransactServiceProtocol {
    func transferAndWaitArrivalWrapper(
        _ transferRequest: XcmTransferRequest,
        destinationChainAsset: ChainAsset,
        signer: SigningWrapperProtocol
    ) -> XcmTransferArrivalWrapper {
        let monitoringService = depositMonitorFactory(
            transferRequest.unweighted.destination.accountId,
            destinationChainAsset,
            self
        )

        let monitoringWrapper = monitoringService.useMonitoringWrapper()

        let submittionOperation = AsyncClosureOperation<XcmSubmitExtrinsic> { completion in
            self.transferService.submit(
                request: transferRequest,
                signer: signer,
                runningIn: self.workingQueue
            ) { result in
                // cancel monitoring in case transaction submission failed
                if case .failure = result {
                    monitoringWrapper.cancel()
                }

                completion(result)
            }
        }

        let mappingOperation = ClosureOperation<Balance> {
            _ = try submittionOperation.extractNoCancellableResultData()

            let arrivedAmount = try monitoringWrapper.targetOperation.extractNoCancellableResultData()

            self.logger.debug("Arrived amount: \(String(arrivedAmount))")

            return min(arrivedAmount, transferRequest.unweighted.amount)
        }

        mappingOperation.addDependency(monitoringWrapper.targetOperation)
        mappingOperation.addDependency(submittionOperation)

        let dependencies = monitoringWrapper.allOperations + [submittionOperation]

        return XcmTransferArrivalWrapper(
            submissionOperation: submittionOperation,
            arrivalWrapper: CompoundOperationWrapper(targetOperation: mappingOperation, dependencies: dependencies)
        )
    }

    func submitTransferWrapper(
        _ transferRequest: XcmTransferRequest,
        signer: SigningWrapperProtocol
    ) -> CompoundOperationWrapper<ExtrinsicSubmittedModel> {
        let submitOperation = AsyncClosureOperation<ExtrinsicSubmittedModel> { completion in
            self.transferService.submit(
                request: transferRequest,
                signer: signer,
                runningIn: self.workingQueue
            ) { result in
                switch result {
                case let .success(model):
                    completion(.success(model.submittedModel))
                case let .failure(error):
                    completion(.failure(error))
                }
            }
        }

        return CompoundOperationWrapper(targetOperation: submitOperation)
    }
}
