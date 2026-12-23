import Foundation
import NovaModuleSeam

enum DataValidationScope {
    static var currentObserver: DataValidationObserving? {
        ModuleSeamScope.current?.observer as? DataValidationObserving
    }
}
