import Foundation
import Operation_iOS

enum AssetExchangeExecutionManagerError: Error {
    case invalidRouteDetails
}

typealias AssetExchangeOperationExecutionStartClosure = (Int) -> Void

final class AssetExchangeExecutionManager {
    typealias ResultType = AssetExchangeExecutionOutcome

    let operations: [AssetExchangeAtomicOperationProtocol]
    let fee: AssetExchangeFee
    let operationQueue: OperationQueue
    let syncQueue: DispatchQueue
    let operationStartClosure: AssetExchangeOperationExecutionStartClosure
    let notificationQueue: DispatchQueue
    let logger: LoggerProtocol

    private var completionClosure: ((Result<ResultType, Error>) -> Void)?
    private let callStore = CancellableCallStore()
    private var measuredAmountIn: Balance?
    private var isFinished: Bool = false

    init(
        operations: [AssetExchangeAtomicOperationProtocol],
        fee: AssetExchangeFee,
        operationQueue: OperationQueue,
        operationStartClosure: @escaping AssetExchangeOperationExecutionStartClosure,
        notificationQueue: DispatchQueue,
        logger: LoggerProtocol
    ) {
        self.operations = operations
        self.fee = fee
        self.operationQueue = operationQueue
        self.operationStartClosure = operationStartClosure
        self.notificationQueue = notificationQueue
        self.logger = logger

        syncQueue = DispatchQueue(label: "io.novawallet.asset.exchange.exec.\(UUID().uuidString)")
    }

    private func complete(with result: Result<ResultType, Error>) {
        isFinished = true
        completionClosure?(result)
    }

    private func startFirstSegmentExecution() {
        notifyStart(of: 0)

        do {
            let initialAmount = try fee.getInitialAmountIn()

            executeSegment(at: 0, amountIn: initialAmount)
        } catch {
            logger.error("Failed first segment processing: \(error)")
            complete(with: .failure(error))
        }
    }

    private func executeSegment(at index: Int, amountIn: Balance) {
        guard !isFinished else {
            return
        }

        logger.debug("Executing swap \(index)")

        let shouldReplaceBuyWithSell = index != 0
        let swapLimit = operations[index].swapLimit.replacingAmountIn(
            amountIn,
            shouldReplaceBuyWithSell: shouldReplaceBuyWithSell
        )

        // the next segment spends this one's output, so it must come from a block that can't be reverted
        let wrapper = operations[index].executeStepWrapper(
            for: swapLimit,
            hasNextOperation: index < operations.count - 1
        )

        executeCancellable(
            wrapper: wrapper,
            inOperationQueue: operationQueue,
            backingCallIn: callStore,
            runningCallbackIn: syncQueue
        ) { [weak self] result in
            switch result {
            case let .success(stepOutcome):
                self?.handle(stepOutcome: stepOutcome, of: index)
            case let .failure(error):
                self?.logger.error("Failed swap exec \(index): \(error)")
                self?.complete(with: .failure(error))
            }
        }
    }

    private func handle(stepOutcome: AssetExchangeStepOutcome, of index: Int) {
        switch stepOutcome {
        case let .executed(step):
            if index == 0 {
                measuredAmountIn = step.amountIn
            }

            logger.debug("Executed swap \(index): \(String(step.amountOut))")
            correctAmountAndExecuteNext(after: index, step: step)
        case let .handedOff(handoff):
            logger.debug("Handed off swap \(index)")

            let nextIndex = index + 1
            let remainingFromOperation = nextIndex < operations.count ? nextIndex : nil

            let outcome = ResultType.handedOff(
                handoff,
                remainingFromOperation: remainingFromOperation,
                amountIn: measuredAmountIn
            )
            complete(with: .success(outcome))
        }
    }

    private func correctAmountAndExecuteNext(after currentSegment: Int, step: AssetExchangeExecutedStep) {
        if currentSegment == operations.count - 1 {
            let received = step.isOutputVerified ? step.amountOut : nil
            complete(with: .success(.completed(amountOut: received, amountIn: measuredAmountIn)))
            return
        }

        let nextSegment = currentSegment + 1

        notifyStart(of: nextSegment)

        do {
            let leaveOnAccount = try fee.operationFees[nextSegment].totalAmountToPayFromSelectedAccount()

            logger.debug("Amount for fee: \(Balance(leaveOnAccount))")

            let correctedAmount = step.amountOut.subtractOrZero(leaveOnAccount)

            executeSegment(at: nextSegment, amountIn: correctedAmount)
        } catch {
            logger.error("Failed segment processing \(nextSegment): \(error)")
            complete(with: .failure(error))
        }
    }

    private func notifyStart(of index: Int) {
        notificationQueue.async { [weak self] in
            self?.operationStartClosure(index)
        }
    }
}

extension AssetExchangeExecutionManager: Longrunable {
    func start(with completionClosure: @escaping (Result<ResultType, Error>) -> Void) {
        syncQueue.async {
            guard !self.isFinished else {
                return
            }

            self.completionClosure = completionClosure

            self.startFirstSegmentExecution()
        }
    }

    func cancel() {
        syncQueue.async {
            guard !self.isFinished else {
                return
            }

            self.isFinished = true
            self.callStore.cancel()
        }
    }
}
