import UIKit
import UIKit_iOS

final class SwapTokenIconView: UIView {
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

    private var networkIconViewModel: ImageViewModelProtocol?

    override init(frame: CGRect) {
        super.init(frame: frame)

        setupLayout()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func bind(tokenIcon: ImageViewModelProtocol?, networkIcon: ImageViewModelProtocol?) {
        tokenIconView.bind(
            viewModel: tokenIcon,
            size: CGSize(width: Constants.iconSize, height: Constants.iconSize)
        )

        networkIconViewModel?.cancel(on: networkIconView)
        networkIconViewModel = networkIcon
        networkIconView.image = nil

        networkIcon?.loadImage(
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

extension SwapTokenIconView {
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
