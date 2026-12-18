import UIKit
import Operation_iOS

final class ExchangerDepositAuthorization {
    private let orderId: String
    private let tracker: ExchangerOrderTracking
    private let recordId: UUID
    private let apiClient: ExchangerApiClientProtocol
    private let notificationCenter: NotificationCenter
    private let mutex = NSLock()
    private var observer: NSObjectProtocol?
    private var interruption: UUID?

    init(
        orderId: String,
        recordId: UUID,
        tracker: ExchangerOrderTracking,
        apiClient: ExchangerApiClientProtocol,
        notificationCenter: NotificationCenter = .default
    ) {
        self.orderId = orderId
        self.recordId = recordId
        self.tracker = tracker
        self.apiClient = apiClient
        self.notificationCenter = notificationCenter

        observer = notificationCenter.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.markInterrupted()
        }
    }

    deinit {
        if let observer {
            notificationCenter.removeObserver(observer)
        }
    }

    var submissionGuard: TransactionSubmissionGuard {
        TransactionSubmissionGuard(refreshIfNeeded: refreshIfNeeded, isValid: isValid)
    }
}

private extension ExchangerDepositAuthorization {
    func markInterrupted() {
        mutex.lock()
        interruption = UUID()
        mutex.unlock()
    }

    func isValid() -> Bool {
        mutex.lock()
        defer { mutex.unlock() }

        return interruption == nil && tracker.isAwaitingDeposit(for: recordId, orderId: orderId)
    }

    func refreshIfNeeded() throws -> CompoundOperationWrapper<Void> {
        guard tracker.isAwaitingDeposit(for: recordId, orderId: orderId) else {
            throw ExchangerOrderVerificationError.notAwaitingDeposit
        }

        mutex.lock()
        let current = interruption
        mutex.unlock()

        guard let current else {
            return .createWithResult(())
        }

        let statusWrapper = apiClient.createOrderStatusWrapper(orderId: orderId, intent: .userDriven)
        let verification = ClosureOperation<Void> {
            let status = try statusWrapper.targetOperation.extractNoCancellableResultData()

            guard status.orderId == self.orderId, status.state == .awaitingDeposit else {
                throw ExchangerOrderVerificationError.notAwaitingDeposit
            }

            self.mutex.lock()
            defer { self.mutex.unlock() }

            guard current == self.interruption else {
                throw TransactionSubmissionGuard.Rejected()
            }

            self.interruption = nil
        }

        verification.addDependency(statusWrapper.targetOperation)

        return statusWrapper.insertingTail(operation: verification)
    }
}
