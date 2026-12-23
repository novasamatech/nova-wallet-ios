import Foundation

final class SwapHistoryFilterPresenter {
    weak var view: WalletHistoryFilterViewProtocol?
    let wireframe: SwapHistoryFilterWireframeProtocol
    let initialFilter: SwapHistoryFilter

    private var filter: SwapHistoryFilter

    init(filter: SwapHistoryFilter, wireframe: SwapHistoryFilterWireframeProtocol) {
        initialFilter = filter
        self.filter = filter
        self.wireframe = wireframe
    }
}

private extension SwapHistoryFilterPresenter {
    func updateView() {
        let statusItems = SwapHistoryStatusGroup.allCases.map {
            WalletHistoryFilterItemViewModel(title: $0.title, isOn: filter.statuses.contains($0))
        }

        let routeItems = SwapHistoryRouteGroup.allCases.map {
            WalletHistoryFilterItemViewModel(title: $0.title, isOn: filter.routes.contains($0))
        }

        let viewModel = WalletHistoryFilterViewModel(
            sections: [
                .init(title: SwapHistoryFilterSection.show.title, items: statusItems),
                .init(title: SwapHistoryFilterSection.route.title, items: routeItems)
            ],
            canApply: filter != initialFilter,
            canReset: !filter.isAll
        )

        view?.didReceive(viewModel: viewModel)
    }

    func toggled(_ indexPath: IndexPath) -> SwapHistoryFilter? {
        var newFilter = filter

        switch SwapHistoryFilterSection(rawValue: indexPath.section) {
        case .show:
            let group = SwapHistoryStatusGroup.allCases[indexPath.row]
            newFilter.statuses.formSymmetricDifference([group])
        case .route:
            let group = SwapHistoryRouteGroup.allCases[indexPath.row]
            newFilter.routes.formSymmetricDifference([group])
        case .none:
            return nil
        }

        return newFilter.statuses.isEmpty || newFilter.routes.isEmpty ? nil : newFilter
    }
}

extension SwapHistoryFilterPresenter: WalletHistoryFilterPresenterProtocol {
    func setup() {
        updateView()
    }

    func toggleFilterItem(at indexPath: IndexPath) {
        if let newFilter = toggled(indexPath) {
            filter = newFilter
        }

        updateView()
    }

    func apply() {
        wireframe.complete(view: view, applying: filter)
    }

    func reset() {
        filter = .all
        updateView()
    }
}
