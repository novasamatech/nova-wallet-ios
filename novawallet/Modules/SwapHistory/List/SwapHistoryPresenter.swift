import Foundation
import Foundation_iOS

final class SwapHistoryPresenter {
    weak var view: SwapHistoryViewProtocol?
    let wireframe: SwapHistoryWireframeProtocol
    let interactor: SwapHistoryInteractorInputProtocol
    let viewModelFactory: SwapHistoryViewModelFactoryProtocol

    private var model: SwapHistoryModel?
    private var prices: [AssetModel.PriceId: PriceData] = [:]
    private var filter: SwapHistoryFilter = .all
    private var isStatusConnectionLost = false

    init(
        interactor: SwapHistoryInteractorInputProtocol,
        wireframe: SwapHistoryWireframeProtocol,
        viewModelFactory: SwapHistoryViewModelFactoryProtocol,
        localizationManager: LocalizationManagerProtocol
    ) {
        self.interactor = interactor
        self.wireframe = wireframe
        self.viewModelFactory = viewModelFactory
        self.localizationManager = localizationManager
    }
}

private extension SwapHistoryPresenter {
    func updateView() {
        guard let model else {
            return
        }

        let params = SwapHistoryViewModelParams(model: model, prices: prices, filter: filter, date: Date())

        view?.didReceive(sections: viewModelFactory.createSections(from: params, locale: selectedLocale))
    }

    func provideConnectionMessage() {
        let message = isStatusConnectionLost
            ? R.string(preferredLanguages: selectedLocale.rLanguages).localizable.connectionErrorMessage_v2_2_0()
            : nil

        view?.didReceive(connectionMessage: message)
    }
}

extension SwapHistoryPresenter: SwapHistoryPresenterProtocol {
    func setup() {
        view?.didReceive(isFilterActive: false)
        interactor.setup()
    }

    func selectItem(with identifier: String) {
        guard let recordId = UUID(uuidString: identifier) else {
            return
        }

        wireframe.showOperation(from: view, recordId: recordId)
    }

    func showFilter() {
        wireframe.showFilter(from: view, filter: filter) { [weak self] newFilter in
            self?.filter = newFilter
            self?.view?.didReceive(isFilterActive: !newFilter.isAll)
            self?.updateView()
        }
    }

    func close() {
        wireframe.close(view: view)
    }
}

extension SwapHistoryPresenter: SwapHistoryInteractorOutputProtocol {
    func didReceive(model: SwapHistoryModel) {
        self.model = model
        updateView()
    }

    func didReceive(prices: [AssetModel.PriceId: PriceData]) {
        self.prices = prices
        updateView()
    }

    func didReceive(lostOrderIds: Set<UUID>) {
        isStatusConnectionLost = !lostOrderIds.isEmpty
        provideConnectionMessage()
    }
}

extension SwapHistoryPresenter: Localizable {
    func applyLocalization() {
        if let view, view.isSetup {
            updateView()
            provideConnectionMessage()
        }
    }
}
