import Foundation
import Foundation_iOS

final class WalletHistoryFilterPresenter {
    weak var view: WalletHistoryFilterViewProtocol?
    var wireframe: WalletHistoryFilterWireframeProtocol!

    let initialFilter: WalletHistoryFilter

    private(set) var currentFilter: WalletHistoryFilter

    init(filter: WalletHistoryFilter) {
        initialFilter = filter
        currentFilter = filter
    }

    private func createViewModel() -> WalletHistoryFilterViewModel {
        let items = WalletHistoryFilterRow.allCases.map { row in
            WalletHistoryFilterItemViewModel(title: row.title, isOn: currentFilter.contains(row.filter))
        }

        let title = LocalizableResource { locale in
            R.string(preferredLanguages: locale.rLanguages).localizable.walletFiltersHeader()
        }

        return WalletHistoryFilterViewModel(
            sections: [.init(title: title, items: items)],
            canApply: currentFilter != initialFilter,
            canReset: currentFilter != .all
        )
    }
}

extension WalletHistoryFilterPresenter: WalletHistoryFilterPresenterProtocol {
    func setup() {
        view?.didReceive(viewModel: createViewModel())
    }

    func toggleFilterItem(at indexPath: IndexPath) {
        guard let filter = WalletHistoryFilterRow(rawValue: indexPath.row)?.filter else {
            return
        }

        let newFilter = currentFilter.symmetricDifference(filter)

        if newFilter != [] {
            currentFilter = newFilter

            view?.didConfirm(viewModel: createViewModel())
        } else {
            view?.didReceive(viewModel: createViewModel())
        }
    }

    func apply() {
        wireframe.proceed(from: view, applying: currentFilter)
    }

    func reset() {
        currentFilter = .all
        view?.didReceive(viewModel: createViewModel())
    }
}
