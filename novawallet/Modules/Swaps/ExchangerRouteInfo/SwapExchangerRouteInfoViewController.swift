import UIKit
import Foundation_iOS

final class SwapExchangerRouteInfoViewController: UIViewController, ViewHolder {
    typealias RootViewType = SwapExchangerRouteInfoViewLayout

    private let payChainAsset: ChainAsset
    private let receiveChainAsset: ChainAsset

    init(
        payChainAsset: ChainAsset,
        receiveChainAsset: ChainAsset,
        localizationManager: LocalizationManagerProtocol
    ) {
        self.payChainAsset = payChainAsset
        self.receiveChainAsset = receiveChainAsset

        super.init(nibName: nil, bundle: nil)

        self.localizationManager = localizationManager
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = SwapExchangerRouteInfoViewLayout()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        setupLocalization()

        rootView.termsView.actionButton.addTarget(self, action: #selector(actionTerms), for: .touchUpInside)
        rootView.payTokenView.bind(chainAsset: payChainAsset)
        rootView.receiveTokenView.bind(chainAsset: receiveChainAsset)
    }
}

// MARK: Private

private extension SwapExchangerRouteInfoViewController {
    func setupLocalization() {
        let strings = R.string(preferredLanguages: selectedLocale.rLanguages).localizable

        rootView.titleLabel.text = strings.swapsExchangerInfoTitle()
        rootView.introLabel.text = strings.swapsExchangerInfoIntro()

        rootView.stepsView.bind(steps: [
            strings.swapsExchangerInfoStepSend(),
            strings.swapsExchangerInfoStepExchange(),
            strings.swapsExchangerInfoStepReceive()
        ])

        rootView.timeView.bind(
            title: strings.swapsExchangerInfoTimeTitle(),
            details: strings.swapsExchangerInfoTimeDetails()
        )

        rootView.estimateView.bind(
            title: strings.swapsExchangerInfoEstimateTitle(),
            details: strings.swapsExchangerInfoEstimateDetails()
        )

        rootView.termsView.actionButton.imageWithTitleView?.title = strings.swapsExchangerTermsLink()
        rootView.termsView.actionButton.invalidateLayout()
    }

    @objc func actionTerms() {
        showWeb(url: ApplicationConfig.shared.exchangerTermsURL, from: self, style: .automatic)
    }
}

// MARK: WebPresentable

extension SwapExchangerRouteInfoViewController: WebPresentable {}

// MARK: Localizable

extension SwapExchangerRouteInfoViewController: Localizable {
    func applyLocalization() {
        if isViewLoaded {
            setupLocalization()
        }
    }
}
