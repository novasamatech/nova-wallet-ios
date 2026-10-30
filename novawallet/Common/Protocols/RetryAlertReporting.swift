import Foundation
import NovaModuleSeam

enum RetryAlertReporting {
    static func reporting(_ retryAction: @escaping () -> Void) -> () -> Void {
        guard let scope = ModuleSeamScope.current else {
            return retryAction
        }

        let alert = RetryAlertId()
        let observer = scope.observer as? RetryAlertObserving
        observer?.didPresentRetryAlert(alert)

        return { [weak observer, weak scope] in
            observer?.didTapRetry(alert)

            guard let scope else {
                retryAction()
                return
            }

            ModuleSeamScope.$current.withValue(scope) {
                retryAction()
            }
        }
    }
}
