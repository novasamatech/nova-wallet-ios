import Foundation
import Foundation_iOS
import NovaModuleSeam

protocol GetTokenOptionsViewProtocol: ControllerBackedProtocol {
    func didReceive(viewModels: [LocalizableResource<TokenOperationTableViewCell.Model>])
}

@ModuleSeam
protocol GetTokenOptionsPresenterProtocol: AnyObject {
    func setup()
    func selectOption(at index: Int)
}

@ModuleSeam
protocol GetTokenOptionsWireframeProtocol: AnyObject {
    func complete(on view: GetTokenOptionsViewProtocol?, result: GetTokenOptionsResult)
}

protocol GetTokenOptionsInteractorInputProtocol: AnyObject {
    func setup()
}

protocol GetTokenOptionsInteractorOutputProtocol: AnyObject {
    func didReceive(model: GetTokenOptionsModel)
}

extension GetTokenOptionsPresenterProtocolSeam: GetTokenOptionsPresenterProtocolForwarding {}
extension GetTokenOptionsWireframeProtocolSeam: GetTokenOptionsWireframeProtocolForwarding {}
