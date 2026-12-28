import UIKit
import UIKit_iOS

final class SwapRouteDetailsViewLayout: ScrollableContainerLayoutView {
    let titleView: MultiValueView = .create { view in
        view.valueTop.apply(style: .boldTitle1Primary)
        view.valueTop.textAlignment = .left
        view.valueBottom.textAlignment = .left
        view.valueBottom.apply(style: .regularSubhedlineSecondary)
        view.valueBottom.numberOfLines = 0
        view.spacing = 8
    }

    let routeDetailsView = SwapRouteDetailsView()

    let exchangerNoteLabel: UILabel = .create { view in
        view.apply(style: .footnoteSecondary)
        view.numberOfLines = 0
        view.isHidden = true
    }

    let exchangerTermsButton: RoundedButton = .create { view in
        view.applyLinkStyle()
    }

    private let exchangerTermsContainer: UIView = .create { view in
        view.isHidden = true
    }

    override func setupLayout() {
        insertSwapBackground()

        super.setupLayout()

        addArrangedSubview(titleView, spacingAfter: 24)
        addArrangedSubview(routeDetailsView, spacingAfter: 24)
        addArrangedSubview(exchangerNoteLabel, spacingAfter: 16)

        exchangerTermsContainer.addSubview(exchangerTermsButton)
        exchangerTermsButton.snp.makeConstraints { make in
            make.top.bottom.leading.equalToSuperview()
            make.trailing.lessThanOrEqualToSuperview()
        }

        addArrangedSubview(exchangerTermsContainer)
    }

    func setExchangerDetails(isExchange: Bool, isEstimate: Bool) {
        titleView.valueBottom.isHidden = isExchange
        exchangerNoteLabel.isHidden = !isExchange || !isEstimate
        exchangerTermsContainer.isHidden = !isExchange
    }
}
