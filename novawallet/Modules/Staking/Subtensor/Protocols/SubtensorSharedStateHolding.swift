import Foundation
import NovaModuleSeam

@ModuleSeam
protocol SubtensorSharedStateHolding {
    var state: SubtensorSharedStateProtocol { get }
}
