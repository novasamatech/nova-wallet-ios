import UIKit
import Operation_iOS
import NovaCrypto

protocol ExchangerOrderApproving: SigningPreauthorizing {
    func checkAuthorization() throws
}

final class ExchangerDepositSigner: SigningWrapperProtocol, ExchangerOrderApproving {
    private let signer: AuthorizeOnceSigningWrapper
    private let mutex = NSLock()
    private var interrupted = false
    private var observer: NSObjectProtocol?

    init(_ local: SigningWrapper) {
        // Each execution plan owns one deposit signer. Never share approval across attempts.
        signer = AuthorizeOnceSigningWrapper(
            signer: local,
            signaturesPerAuthorization: 1,
            settingsManager: local.settingsManager
        )
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func preauthorize() throws {
        guard signer.settingsManager.pinConfirmationEnabled == true else {
            return
        }

        observer = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.mutex.withLock { self.interrupted = true }
        }

        try signer.preauthorize()
    }

    func checkAuthorization() throws {
        guard !mutex.withLock({ interrupted }) else {
            throw SigningWrapperError.pinCheckNotPassed
        }
    }

    func sign(_ originalData: Data, context: ExtrinsicSigningContext) throws -> IRSignatureProtocol {
        try checkAuthorization()

        return try signer.sign(originalData, context: context)
    }
}

final class ExchangerDepositAuthorization {
    private let orderId: String
    private let tracker: ExchangerOrderTracking
    private let recordId: UUID
    private let notificationCenter: NotificationCenter
    private let mutex = NSLock()
    private var observer: NSObjectProtocol?
    private var interruption: UUID?

    init(
        orderId: String,
        recordId: UUID,
        tracker: ExchangerOrderTracking,
        notificationCenter: NotificationCenter = .default
    ) {
        self.orderId = orderId
        self.recordId = recordId
        self.tracker = tracker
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

        let statusWrapper = tracker.createOrderStatusWrapper(for: recordId, orderId: orderId, intent: .userDriven)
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
