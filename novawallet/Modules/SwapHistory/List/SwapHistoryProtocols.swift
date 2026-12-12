import Foundation

protocol SwapHistoryViewProtocol: ControllerBackedProtocol {
    func didReceive(sections: [TransactionSectionModel])
    func didReceive(isFilterActive: Bool)
    func didReceive(connectionMessage: String?)
}

protocol SwapHistoryPresenterProtocol: AnyObject {
    func setup()
    func selectItem(with identifier: String)
    func showFilter()
    func close()
}

protocol SwapHistoryInteractorInputProtocol: AnyObject {
    func setup()
}

protocol SwapHistoryInteractorOutputProtocol: AnyObject {
    func didReceive(model: SwapHistoryModel)
    func didReceive(prices: [AssetModel.PriceId: PriceData])
    func didReceive(lostOrderIds: Set<UUID>)
}

protocol SwapHistoryWireframeProtocol: AnyObject {
    func showFilter(
        from view: SwapHistoryViewProtocol?,
        filter: SwapHistoryFilter,
        completion: @escaping (SwapHistoryFilter) -> Void
    )

    func showOperation(from view: SwapHistoryViewProtocol?, recordId: UUID)

    func close(view: SwapHistoryViewProtocol?)
}
