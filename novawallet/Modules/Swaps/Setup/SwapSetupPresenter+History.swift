import Foundation

extension SwapSetupPresenter {
    func showHistory() {
        wireframe.showSwapHistory(from: view)
    }

    func didReceiveSwapHistory(hasRunningExchange: Bool) {
        view?.didReceiveHistory(hasRunningExchange: hasRunningExchange)
    }
}
