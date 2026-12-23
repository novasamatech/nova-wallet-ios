import Foundation
import Foundation_iOS
import BigInt

final class StakingMainPresenter {
    weak var view: StakingMainViewProtocol?
    let interactor: StakingMainInteractorInputProtocol
    let wireframe: StakingMainWireframeProtocol

    let childPresenterFactory: StakingMainPresenterFactoryProtocol
    let viewModelFactory: StakingMainViewModelFactoryProtocol
    let announcementViewModelFactory: AnnouncementViewModelFactoryProtocol
    let stakingOption: Multistaking.ChainAssetOption
    let logger: LoggerProtocol?

    private var announcements: [Announcement] = []
    private var childPresenter: StakingMainChildPresenterProtocol?
    private var period: StakingRewardFiltersPeriod?

    init(
        interactor: StakingMainInteractorInputProtocol,
        wireframe: StakingMainWireframeProtocol,
        stakingOption: Multistaking.ChainAssetOption,
        childPresenterFactory: StakingMainPresenterFactoryProtocol,
        viewModelFactory: StakingMainViewModelFactoryProtocol,
        announcementViewModelFactory: AnnouncementViewModelFactoryProtocol,
        localizationManager: LocalizationManagerProtocol,
        logger: LoggerProtocol?
    ) {
        self.interactor = interactor
        self.wireframe = wireframe
        self.stakingOption = stakingOption
        self.childPresenterFactory = childPresenterFactory
        self.viewModelFactory = viewModelFactory
        self.announcementViewModelFactory = announcementViewModelFactory
        self.logger = logger
        self.localizationManager = localizationManager
    }
}

// MARK: - Private

private extension StakingMainPresenter {
    func provideMainViewModel() {
        let viewModel = viewModelFactory.createMainViewModel(chainAsset: stakingOption.chainAsset)

        view?.didReceive(viewModel: viewModel)
    }

    func createAnnouncementViewModel() -> AnnouncementViewModel? {
        announcementViewModelFactory.createChainViewModel(
            from: announcements,
            chainId: stakingOption.chainAsset.chain.chainId,
            locale: selectedLocale
        )
    }

    func provideAnnouncementModel() {
        view?.didReceiveAnnouncement(viewModel: createAnnouncementViewModel())
    }
}

// MARK: - StakingMainPresenterProtocol

extension StakingMainPresenter: StakingMainPresenterProtocol {
    func setup() {
        // setup default view state
        view?.didReceiveStakingState(viewModel: .undefined)

        provideMainViewModel()

        if childPresenter == nil, let view = view {
            childPresenter = childPresenterFactory.createPresenter(
                for: stakingOption,
                view: view
            )

            childPresenter?.setup()
        }

        interactor.setup()
    }

    func performRedeemAction() {
        childPresenter?.performRedeemAction()
    }

    func performRebondAction() {
        childPresenter?.performRebondAction()
    }

    func performClaimRewards() {
        childPresenter?.performClaimRewards()
    }

    func networkInfoViewDidChangeExpansion(isExpanded: Bool) {
        interactor.saveNetworkInfoViewExpansion(isExpanded: isExpanded)
    }

    func performManageAction(_ action: StakingManageOption) {
        childPresenter?.performManageAction(action)
    }

    func performAlertAction(_ alert: StakingAlert) {
        childPresenter?.performAlertAction(alert)
    }

    func selectPeriod() {
        wireframe.showPeriodSelection(
            from: view,
            initialState: period,
            delegate: self
        ) { [weak self] in
            self?.view?.didEditRewardFilters()
        }
    }

    func selectAnnouncementLink() {
        guard let url = createAnnouncementViewModel()?.link?.url else { return }

        wireframe.openBrowser(with: .query(string: url.absoluteString))
    }
}

// MARK: - StakingMainInteractorOutputProtocol

extension StakingMainPresenter: StakingMainInteractorOutputProtocol {
    func didReceiveExpansion(_ isExpanded: Bool) {
        view?.expandNetworkInfoView(isExpanded)
    }

    func didReceiveRewardFilter(_ period: StakingRewardFiltersPeriod) {
        self.period = period
        childPresenter?.selectPeriod(period)
    }

    func didReceiveAnnouncements(_ announcements: [Announcement]) {
        guard self.announcements != announcements else { return }

        self.announcements = announcements

        provideAnnouncementModel()
    }
}

// MARK: - Localizable

extension StakingMainPresenter: Localizable {
    func applyLocalization() {
        if let view = view, view.isSetup {
            provideAnnouncementModel()
        }
    }
}

// MARK: - StakingRewardFiltersDelegate

extension StakingMainPresenter: StakingRewardFiltersDelegate {
    func stackingRewardFilter(didSelectFilter filter: StakingRewardFiltersPeriod) {
        interactor.save(filter: filter)
    }
}
