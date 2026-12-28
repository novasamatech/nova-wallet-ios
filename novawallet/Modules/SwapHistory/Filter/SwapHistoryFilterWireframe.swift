import Foundation

final class SwapHistoryFilterWireframe: SwapHistoryFilterWireframeProtocol {
    let completion: (SwapHistoryFilter) -> Void

    init(completion: @escaping (SwapHistoryFilter) -> Void) {
        self.completion = completion
    }

    func complete(view: WalletHistoryFilterViewProtocol?, applying filter: SwapHistoryFilter) {
        completion(filter)
        view?.controller.navigationController?.dismiss(animated: true)
    }
}
