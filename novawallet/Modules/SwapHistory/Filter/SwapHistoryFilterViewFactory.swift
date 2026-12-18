import Foundation
import Foundation_iOS

struct SwapHistoryFilterViewFactory {
    static func createView(
        filter: SwapHistoryFilter,
        completion: @escaping (SwapHistoryFilter) -> Void
    ) -> WalletHistoryFilterViewProtocol? {
        let presenter = SwapHistoryFilterPresenter(
            filter: filter,
            wireframe: SwapHistoryFilterWireframe(completion: completion)
        )

        let view = WalletHistoryFilterViewController(
            presenter: presenter,
            localizationManager: LocalizationManager.shared,
            usesSwapBackground: true
        )

        presenter.view = view

        return view
    }
}
