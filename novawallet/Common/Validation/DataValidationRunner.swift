import Foundation

final class DataValidationRunner {
    let validators: [DataValidating]

    private var lastIndex: Int = 0
    private var completionClosure: DataValidationRunnerCompletion?
    private var resumeClosure: DataValidationRunnerResumeClosure?
    private var stopClosure: DataValidationRunnerStopClosure?
    private weak var observer: DataValidationObserving?

    init(validators: [DataValidating]) {
        self.validators = validators
        observer = DataValidationScope.currentObserver
    }

    deinit {
        lastIndex = 0
        report(.released)
    }

    private func report(_ event: @autoclosure () -> DataValidationEvent) {
        observer?.didObserveValidation(event(), runner: ObjectIdentifier(self))
    }

    private func runValidation(from startIndex: Int) {
        resumeClosure?(startIndex)

        for index in startIndex ..< validators.count {
            if let problem = validators[index].validate(notifying: self) {
                report(.stopped(validators[index].validationId, problem))
                stopClosure?(problem)

                switch problem {
                case .warning:
                    lastIndex = index
                    return
                case .asyncProcess:
                    lastIndex = index
                    return
                case .error:
                    return
                }
            }
        }

        completionClosure?()
    }
}

extension DataValidationRunner: DataValidationRunnerProtocol {
    func runValidation(
        notifyingOnSuccess completionClosure: @escaping DataValidationRunnerCompletion,
        notifyingOnStop stopClosure: DataValidationRunnerStopClosure?,
        notifyingOnResume resumeClosure: DataValidationRunnerResumeClosure?
    ) {
        self.completionClosure = completionClosure
        self.stopClosure = stopClosure
        self.resumeClosure = resumeClosure

        runValidation(from: 0)
    }
}

extension DataValidationRunner: DataValidatingDelegate {
    func didCompleteWarningHandling() {
        report(.resumed)
        runValidation(from: lastIndex + 1)
    }

    func didCompleteAsyncHandling() {
        report(.resumed)
        runValidation(from: lastIndex + 1)
    }
}
