import UIKit
import NovaModuleSeam

protocol SwapTokenSelectViewProtocol: ControllerBackedProtocol {
    var isFrontmost: Bool { get }

    func didReceive(title: String)
    func didReceive(chips: [SwapTokenSelectChipViewModel])
    func didReceive(list: SwapTokenSelectListViewModel)
    func didCompleteNetworkSelection()
    func notifyWhenFrontmost()
}

@ModuleSeam
protocol SwapTokenSelectPresenterProtocol: AnyObject {
    func setup()
    func didBecomeFrontmost()
    func search(query: String)
    func selectChip(_ kind: SwapTokenSelectChipViewModel.Kind)
    func selectToken(with chainAssetId: ChainAssetId)
    func clearPendingSelection()
    func retryRoutes()
    func close()
}

@ModuleSeam
protocol SwapTokenSelectInteractorInputProtocol: AnyObject {
    func setup()
    func enableRouteFailureReporting()
    func refreshRoutes()
    func save(networks: [ChainModel.Id], replacing shownNetworks: Set<ChainModel.Id>)
}

@ModuleSeam
protocol SwapTokenSelectInteractorOutputProtocol: AnyObject {
    func didReceive(assetList: AssetListModel)
    func didReceive(routeUniverse: Set<ChainAssetId>?, chains: [ChainModel.Id: ChainModel])
    func didReceive(swappable: Set<ChainAssetId>)
    func didReceive(exchangerRefusal: ExchangerRegionRefusal?)
    func didReceive(savedNetworks: [ChainModel.Id])
    func didReceive(error: SwapTokenSelectError) -> Bool
}

protocol SwapTokenSelectWireframeProtocol: AlertPresentable, ErrorPresentable, CommonRetryable,
    MessageSheetPresentable, NoAccountSupportPresentable {
    func close(view: SwapTokenSelectViewProtocol?)

    func showNetworkSelection(
        from view: SwapTokenSelectViewProtocol?,
        viewModels: [SwapTokenSelectNetworkViewModel],
        completion: @escaping ([ChainModel.Id]) -> Void
    )

    func presentRoutesRetry(
        on view: SwapTokenSelectViewProtocol?,
        locale: Locale,
        retryAction: @escaping () -> Void,
        skipAction: @escaping () -> Void
    ) -> Bool

    func dismissRoutesRetry(completion: @escaping () -> Void)

    func showAddAccountUnavailable(
        from view: SwapTokenSelectViewProtocol?,
        viewModel: MessageSheetViewModel<UIImage, MessageSheetNoContentViewModel>
    )

    func showNotAvailable(from view: SwapTokenSelectViewProtocol?, viewModel: TitleDetailsSheetViewModel)
}

enum SwapTokenSelectError: Error {
    case routes(Error)
}

extension SwapTokenSelectPresenterProtocolSeam: SwapTokenSelectPresenterProtocolForwarding {}
extension SwapTokenSelectInteractorInputProtocolSeam: SwapTokenSelectInteractorInputProtocolForwarding {}
extension SwapTokenSelectInteractorOutputProtocolSeam: SwapTokenSelectInteractorOutputProtocolForwarding {}
