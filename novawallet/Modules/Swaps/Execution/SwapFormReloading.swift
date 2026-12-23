import UIKit
import NovaAnalytics

protocol SwapFormReloading {
    func reloadForm(with initState: SwapSetupInitState, source: SwapSource)
}

extension SwapExecutionTabFlowHandler {
    func reloadForm(with initState: SwapSetupInitState, source _: SwapSource) {
        formHost?.resetForm(prefilledWith: initState, source: .swapsTab)
    }
}
