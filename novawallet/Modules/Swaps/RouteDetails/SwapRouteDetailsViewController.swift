import UIKit
import Foundation_iOS

final class SwapRouteDetailsViewController: UIViewController, ViewHolder {
    typealias RootViewType = SwapRouteDetailsViewLayout

    let presenter: SwapRouteDetailsPresenterProtocol

    init(presenter: SwapRouteDetailsPresenterProtocol, localizationManager: LocalizationManagerProtocol) {
        self.presenter = presenter
        super.init(nibName: nil, bundle: nil)

        self.localizationManager = localizationManager
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = SwapRouteDetailsViewLayout()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        setupLocalization()
        setupHandlers()

        presenter.setup()
    }

    private func setupLocalization() {
        let strings = R.string(preferredLanguages: selectedLocale.rLanguages).localizable

        rootView.titleView.bind(
            topValue: strings.swapsDetailsRoute(),
            bottomValue: strings.swapRouteDetailsSubtitle()
        )

        rootView.exchangerNoteLabel.text = strings.swapsExchangerRouteNote()
        rootView.exchangerTermsButton.imageWithTitleView?.title = strings.swapsExchangerTermsLink()
        rootView.exchangerTermsButton.invalidateLayout()
    }

    private func setupHandlers() {
        rootView.exchangerTermsButton.addTarget(
            self,
            action: #selector(actionExchangerTerms),
            for: .touchUpInside
        )
    }

    @objc private func actionExchangerTerms() {
        presenter.openExchangerTerms()
    }
}

extension SwapRouteDetailsViewController: SwapRouteDetailsViewProtocol {
    func didReceive(viewModel: SwapRouteDetailsViewModel) {
        rootView.routeDetailsView.bind(viewModel: viewModel)
    }

    func didReceiveExchangerDetails(isExchange: Bool, isEstimate: Bool) {
        rootView.setExchangerDetails(isExchange: isExchange, isEstimate: isEstimate)
    }
}

extension SwapRouteDetailsViewController: Localizable {
    func applyLocalization() {
        if isViewLoaded {
            setupLocalization()
        }
    }
}
