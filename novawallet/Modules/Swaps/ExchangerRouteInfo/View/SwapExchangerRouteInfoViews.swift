import UIKit
import UIKit_iOS

final class SwapExchangerRouteInfoTokenView: UIView {
    let tokenIconView: AssetIconView = .create { view in
        view.backgroundView.cornerRadius = Constants.iconContainerSize / 2
        view.backgroundView.strokeWidth = Constants.iconBorderWidth
        view.contentInsets = UIEdgeInsets(
            top: Constants.iconInset,
            left: Constants.iconInset,
            bottom: Constants.iconInset,
            right: Constants.iconInset
        )
    }

    let networkIconView: UIImageView = .create { view in
        view.contentMode = .scaleAspectFit
        view.layer.cornerRadius = Constants.badgeCornerRadius
        view.clipsToBounds = true
    }

    override init(frame: CGRect) {
        super.init(frame: frame)

        setupLayout()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func bind(chainAsset: ChainAsset) {
        tokenIconView.bind(
            viewModel: AssetIconViewModelFactory().createAssetIconViewModel(from: chainAsset.assetDisplayInfo),
            size: CGSize(width: Constants.iconSize, height: Constants.iconSize)
        )

        ImageViewModelFactory.createChainIconOrDefault(from: chainAsset.chain.icon).loadImage(
            on: networkIconView,
            targetSize: CGSize(width: Constants.badgeSize, height: Constants.badgeSize),
            animated: false
        )
    }

    private func setupLayout() {
        addSubview(tokenIconView)
        tokenIconView.snp.makeConstraints { make in
            make.leading.top.equalToSuperview()
            make.size.equalTo(Constants.iconContainerSize)
        }

        addSubview(networkIconView)
        networkIconView.snp.makeConstraints { make in
            make.leading.top.equalTo(tokenIconView).offset(Constants.badgeOffset)
            make.size.equalTo(Constants.badgeSize)
            make.trailing.bottom.equalToSuperview()
        }
    }
}

extension SwapExchangerRouteInfoTokenView {
    enum Constants {
        static let iconContainerSize: CGFloat = 42
        static let iconInset: CGFloat = 1
        static let iconSize: CGFloat = 40
        static let iconBorderWidth: CGFloat = 1
        static let badgeSize: CGFloat = 16
        static let badgeOffset: CGFloat = 27
        static let badgeCornerRadius: CGFloat = 5
    }
}

final class SwapExchangerRouteInfoCardView: UIView {
    private let stackView: UIStackView = .create { view in
        view.axis = .vertical
        view.alignment = .fill
    }

    init(insets: UIEdgeInsets, spacing: CGFloat) {
        super.init(frame: .zero)

        let backgroundView: RoundedView = .create { $0.apply(style: .swapReviewCard) }
        addSubview(backgroundView)
        backgroundView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }

        stackView.spacing = spacing
        addSubview(stackView)
        stackView.snp.makeConstraints { make in
            make.edges.equalToSuperview().inset(insets)
        }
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
        stackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rows.forEach { stackView.addArrangedSubview($0) }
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
