import Foundation
import UIKit
import UIKit_iOS

final class InlinableAlertView: GenericBorderedView<
    GenericPairValueView<
        UIImageView,
        GenericPairValueView<UILabel, UIView>
    >
> {
    private let learnMoreButton = UIButton()

    private var infoIconView: UIImageView {
        contentView.fView
    }

    private var titleLabel: UILabel {
        contentView.sView.fView
    }

    private var learnMoreButtonContainer: UIView {
        contentView.sView.sView
    }

    private var viewModel: Model?

    var fillColor: UIColor = R.color.colorInfoBlockBackground()! {
        didSet { backgroundView.fillColor = fillColor }
    }

    var learnMoreAction: ((Model.AlertType) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)

        setupLayout()
        setupStyle()
        setupHandlers()
    }
}

// MARK: - Private

private extension InlinableAlertView {
    func setupLayout() {
        contentView.setHorizontalAndSpacing(Constants.infoToContent)
        contentView.stackView.alignment = .top

        contentInsets = Constants.contentInsets

        infoIconView.snp.makeConstraints { make in
            make.width.equalTo(Constants.infoViewSize)
        }

        learnMoreButtonContainer.addSubview(learnMoreButton)
        learnMoreButton.snp.makeConstraints { make in
            make.leading.top.bottom.equalToSuperview()
            make.trailing.lessThanOrEqualToSuperview()
        }
        learnMoreButtonContainer.snp.makeConstraints { make in
            make.height.equalTo(Constants.learnMoreActionHeight)
        }
    }

    func setupStyle() {
        backgroundView.cornerRadius = Constants.cornerRadius
        backgroundView.fillColor = fillColor

        infoIconView.contentMode = .scaleAspectFit

        titleLabel.apply(style: .caption1Primary)
        titleLabel.numberOfLines = 0
        titleLabel.textAlignment = .left
    }

    // MARK: - Actions

    func setupHandlers() {
        learnMoreButton.addTarget(
            self,
            action: #selector(actionLearnMore),
            for: .touchUpInside
        )
    }

    @objc func actionLearnMore() {
        guard let viewModel else { return }

        learnMoreAction?(viewModel.type)
    }
}

// MARK: - Internal

extension InlinableAlertView {
    func bind(_ viewModel: Model) {
        self.viewModel = viewModel

        infoIconView.image = viewModel.icon
        titleLabel.text = viewModel.title

        learnMoreButton.bindLearnMore(
            learnMoreText: viewModel.learnMore.title,
            style: .caption1Secondary
        )
    }
}

// MARK: - Constants

private extension InlinableAlertView {
    enum Constants {
        static let infoToContent: CGFloat = 12

        static let contentInsets: UIEdgeInsets = .init(
            top: 10.0,
            left: 12.0,
            bottom: 4.0,
            right: 12.0
        )
        static let cornerRadius: CGFloat = 12

        static let infoViewSize: CGFloat = 16
        static let learnMoreActionHeight: CGFloat = 32
    }
}
