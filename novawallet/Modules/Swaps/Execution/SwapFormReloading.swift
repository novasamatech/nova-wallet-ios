import UIKit

protocol SwapFormReloading {
    func reloadForm(with initState: SwapSetupInitState, visit: SwapSetupVisit)
}

extension SwapExecutionTabFlowHandler {
    func reloadForm(with initState: SwapSetupInitState, visit: SwapSetupVisit) {
        formHost?.resetForm(prefilledWith: initState, visit: visit)
    }
}
