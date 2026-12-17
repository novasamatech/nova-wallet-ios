import UIKit

final class SwapExchangerRouteInfoViewLayout: ScrollableContainerLayoutView {
    let payTokenView = SwapExchangerRouteInfoTokenView()
    let receiveTokenView = SwapExchangerRouteInfoTokenView()

    let titleLabel: UILabel = .create { view in
        view.apply(style: .boldTitle2Primary)
        view.textAlignment = .center
        view.numberOfLines = 0
    }

    let introLabel: UILabel = .create { view in
        view.apply(style: .regularSubhedlineSecondary)
        view.textAlignment = .center
        view.numberOfLines = 0
    }

    let stepsView = SwapExchangerRouteInfoCardView(insets: Constants.stepsInsets, spacing: Constants.stepsSpacing)
    let timeView = SwapExchangerRouteInfoCardView(insets: Constants.cardInsets, spacing: Constants.cardSpacing)
    let estimateView = SwapExchangerRouteInfoCardView(insets: Constants.cardInsets, spacing: Constants.cardSpacing)
    let termsView = LinkView()

    override func setupLayout() {
        insertSwapBackground()

        super.setupLayout()

        addArrangedSubview(createPairView(), spacingAfter: Constants.pairSpacing)
        addArrangedSubview(titleLabel, spacingAfter: Constants.titleSpacing)

        let introContainer = UIView()
        introContainer.addSubview(introLabel)
        introLabel.snp.makeConstraints { make in
            make.top.bottom.equalToSuperview()
            make.leading.trailing.equalToSuperview().inset(Constants.introHorizontalInset)
        }

        addArrangedSubview(introContainer, spacingAfter: Constants.introSpacing)
        addArrangedSubview(stepsView, spacingAfter: Constants.blockSpacing)
        addArrangedSubview(timeView, spacingAfter: Constants.blockSpacing)
        addArrangedSubview(estimateView, spacingAfter: Constants.termsSpacing)

        let termsContainer = UIView()
        termsContainer.addSubview(termsView)
        termsView.snp.makeConstraints { make in
            make.top.bottom.leading.equalToSuperview()
            make.trailing.lessThanOrEqualToSuperview()
        }

        addArrangedSubview(termsContainer)
    }

    private func createPairView() -> UIView {
        let arrowView: UIImageView = .create { view in
            view.image = R.image.iconForward()?.tinted(with: R.color.colorIconSecondary()!)
            view.contentMode = .center
        }

        let contentView = UIView.hStack(
            alignment: .center,
            distribution: .fill,
            spacing: Constants.pairItemSpacing,
            margins: nil,
            [payTokenView, arrowView, receiveTokenView]
        )

        let pairView = UIView()
        pairView.addSubview(contentView)
        contentView.snp.makeConstraints { make in
            make.top.bottom.centerX.equalToSuperview()
        }

        return pairView
    }
}

extension SwapExchangerRouteInfoViewLayout {
    enum Constants {
        static let pairItemSpacing: CGFloat = 8
        static let pairSpacing: CGFloat = 8
        static let titleSpacing: CGFloat = 11
        static let introSpacing: CGFloat = 15
        static let introHorizontalInset: CGFloat = 20
        static let stepsInsets = UIEdgeInsets(top: 5, left: 12, bottom: 5, right: 12)
        static let stepsSpacing: CGFloat = 8
        static let cardInsets = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        static let cardSpacing: CGFloat = 6
        static let blockSpacing: CGFloat = 12
        static let termsSpacing: CGFloat = 20
    }
}
