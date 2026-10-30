import Foundation
import NovaModuleSeam

@ModuleSeam(refining: AlertPresentable.self)
protocol ErrorPresentable: AnyObject {
    @discardableResult
    func present(error: Error, from view: ControllerBackedProtocol?, locale: Locale?) -> Bool
}
