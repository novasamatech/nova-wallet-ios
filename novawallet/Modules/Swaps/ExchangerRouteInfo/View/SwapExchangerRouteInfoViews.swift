import UIKit
import UIKit_iOS

extension SwapTokenIconView {
    func bind(chainAsset: ChainAsset) {
        bind(
            tokenIcon: AssetIconViewModelFactory().createAssetIconViewModel(from: chainAsset.assetDisplayInfo),
            networkIcon: ImageViewModelFactory.createChainIconOrDefault(from: chainAsset.chain.icon)
        )
    }
}

final class SwapExchangerRouteInfoCardView: GenericBackgroundView<UIStackView> {
    init(insets: UIEdgeInsets, spacing: CGFloat) {
        super.init(wrappedView: UIView.vStack(spacing: spacing, []))

        contentInsets = insets
        apply(style: .swapReviewCard)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func bind(title: String, details: String) {
        let titleLabel = UILabel(style: .semiboldSubhedlinePrimary, textAlignment: .natural)
        titleLabel.text = title

        let detailsLabel = UILabel(style: .footnoteSecondary, textAlignment: .natural)
        detailsLabel.text = details

        setRows([titleLabel, detailsLabel])
    }

    func bind(steps: [String]) {
        setRows(steps.enumerated().map { index, step in
            createStepView(number: index + 1, text: step)
        })
    }
}

private extension SwapExchangerRouteInfoCardView {
    func setRows(_ rows: [UIView]) {
        wrappedView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rows.forEach { wrappedView.addArrangedSubview($0) }
    }

    func createStepView(number: Int, text: String) -> UIView {
        let numberView = BorderedLabelView()
        numberView.apply(style: .stepNumber)
        numberView.backgroundView.cornerRadius = Constants.numberSize / 2
        numberView.titleLabel.text = String(number)
        numberView.titleLabel.textAlignment = .center
        numberView.contentInsets = .zero

        numberView.snp.makeConstraints { make in
            make.size.equalTo(Constants.numberSize)
        }

        let textLabel = UILabel(style: .regularSubhedlinePrimary, numberOfLines: 0)
        textLabel.text = text

        return UIView.hStack(
            alignment: .center,
            distribution: .fill,
            spacing: Constants.numberSpacing,
            margins: nil,
            [numberView, textLabel]
        )
    }
}

extension SwapExchangerRouteInfoCardView {
    enum Constants {
        static let numberSize: CGFloat = 24
        static let numberSpacing: CGFloat = 12
    }
}
