import Foundation
import NovaModuleSeam

enum RetryAlertReporting {
    static func reporting(_ retryAction: @escaping () -> Void) -> () -> Void {
        guard let observer = ModuleSeamScope.current?.observer as? RetryAlertObserving else {
            return retryAction
        }

        let alert = RetryAlertId()
        observer.didPresentRetryAlert(alert)

        return { [weak observer] in
            observer?.didTapRetry(alert)
            retryAction()
        }
    }
}
