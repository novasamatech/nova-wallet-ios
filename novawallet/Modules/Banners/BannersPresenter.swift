import Foundation
import Foundation_iOS

final class BannersPresenter {
    weak var view: BannersViewProtocol?
    weak var moduleOutput: BannersModuleOutputProtocol?
    var locale: Locale

    private let wireframe: BannersWireframeProtocol
    private let interactor: BannersInteractorInputProtocol
    private let viewModelFactory: BannerViewModelFactoryProtocol
    let domain: Banners.Domain

    private let closeActionAvailable: Bool

    private var banners: [Banner]?
    private var closedBanners: ClosedBanners?
    private var localizedResources: BannersLocalizedResources?
    private var hasLoadError = false
    private var setUp: Bool = false

    init(
        interactor: BannersInteractorInputProtocol,
        wireframe: BannersWireframeProtocol,
        viewModelFactory: BannerViewModelFactoryProtocol,
        domain: Banners.Domain,
        locale: Locale,
        closeActionAvailable: Bool
    ) {
        self.interactor = interactor
        self.wireframe = wireframe
        self.viewModelFactory = viewModelFactory
        self.domain = domain
        self.locale = locale
        self.closeActionAvailable = closeActionAvailable
    }

    private func provideBanners() {
        let viewModel = viewModelFactory.createLoadableWidgetViewModel(
            for: banners,
            closedBanners: closedBanners,
            closeAvailable: closeActionAvailable,
            localizedResources: localizedResources
        )

        view?.update(with: viewModel)
    }
}

// MARK: BannersPresenterProtocol

extension BannersPresenter: BannersPresenterProtocol {
    func setup(with availableTextWidth: CGFloat) {
        guard !setUp, availableTextWidth > 0 else { return }

        provideBanners()

        interactor.setup(
            with: locale,
            availableTextWidth: availableTextWidth
        )
        setUp = true
    }

    func action(for bannerId: String) {
        guard
            let banner = banners?.first(where: { $0.id == bannerId }),
            let actionLink = banner.actionLink
        else {
            return
        }

        trackBannerClicked(with: banner.id)

        wireframe.openActionLink(urlString: actionLink)
    }

    func closeBanner(with id: String) {
        interactor.closeBanner(with: id)
    }
}

// MARK: BannersInteractorOutputProtocol

extension BannersPresenter: BannersInteractorOutputProtocol {
    func didReceive(_ bannersFetchResult: BannersFetchResult) {
        hasLoadError = false
        banners = bannersFetchResult.banners
        closedBanners = bannersFetchResult.closedBanners
        localizedResources = bannersFetchResult.localizedResources

        provideBanners()

        moduleOutput?.didReceiveBanners(state: bannersState)
    }

    func didReceive(_ updatedLocalizedResources: BannersLocalizedResources?) {
        hasLoadError = false
        localizedResources = updatedLocalizedResources
        provideBanners()

        moduleOutput?.didUpdateContent(state: bannersState)
    }

    func didReceive(_ updatedClosedBanners: ClosedBanners) {
        closedBanners = updatedClosedBanners

        guard let viewModel = viewModelFactory.createWidgetViewModel(
            for: banners,
            closedBanners: closedBanners,
            closeAvailable: closeActionAvailable,
            localizedResources: localizedResources
        ) else {
            return
        }

        guard !viewModel.banners.isEmpty else {
            moduleOutput?.didReceiveBanners(state: bannersState)
            return
        }

        view?.didCloseBanner(updatedViewModel: viewModel)
    }

    func didReceive(_ error: any Error) {
        switch domain {
        case .assets, .dApps:
            guard localizedResources == nil else { return }

            hasLoadError = true
            moduleOutput?.didReceiveBanners(state: bannersState)
        case .ahmKusama, .ahmPolkadot:
            moduleOutput?.didReceive(error)
        }
    }
}

// MARK: BannersModuleInputProtocol

extension BannersPresenter: BannersModuleInputProtocol {
    var bannersState: BannersState {
        guard !hasLoadError else { return .unavailable }

        guard let banners, let closedBanners else {
            return .loading
        }

        let hasVisibleBanner = banners.contains { banner in
            guard !closedBanners.contains(banner.id) else { return false }

            switch domain {
            case .assets, .dApps:
                return localizedResources?[banner.id] != nil
            case .ahmKusama, .ahmPolkadot:
                return true
            }
        }

        return hasVisibleBanner ? .available : .unavailable
    }

    func refresh() {
        guard let availableTextWidth = view?.getAvailableTextWidth() else { return }

        interactor.refresh(
            for: locale,
            availableTextWidth: availableTextWidth
        )
    }

    func updateLocale(_ newLocale: Locale) {
        guard let availableTextWidth = view?.getAvailableTextWidth() else { return }

        if locale != newLocale, domain == .assets || domain == .dApps {
            localizedResources = nil
            provideBanners()
        }

        locale = newLocale

        guard setUp else { return }

        guard banners != nil else {
            refresh()
            return
        }

        interactor.updateResources(
            for: newLocale,
            availableTextWidth: availableTextWidth
        )
    }
}
