import UIKit

final class SwapTokenSelectSectionHeaderView: UITableViewHeaderFooterView {
    let titleLabel: UILabel = .create { view in
        view.apply(style: .semiboldFootnoteSecondary)
    }

    let subtitleLabel: UILabel = .create { view in
        view.apply(style: .caption1Secondary)
        view.numberOfLines = 0
    }

    override init(reuseIdentifier: String?) {
        super.init(reuseIdentifier: reuseIdentifier)

        var background = UIBackgroundConfiguration.clear()
        background.backgroundColor = R.color.colorBottomSheetBackground()
        backgroundConfiguration = background

        contentView.addSubview(titleLabel)
        titleLabel.snp.makeConstraints { make in
            make.leading.trailing.equalToSuperview().inset(UIConstants.horizontalInset)
            make.top.equalToSuperview().inset(Constants.topInset)
        }

        contentView.addSubview(subtitleLabel)
        subtitleLabel.snp.makeConstraints { make in
            make.leading.trailing.equalToSuperview().inset(UIConstants.horizontalInset)
            make.top.equalTo(titleLabel.snp.bottom).offset(Constants.subtitleSpacing)
            make.bottom.equalToSuperview().inset(Constants.bottomInset).priority(.high)
        }
    }

    func bind(title: String, subtitle: String?) {
        titleLabel.text = title
        subtitleLabel.text = subtitle
        subtitleLabel.isHidden = subtitle == nil
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

extension SwapTokenSelectSectionHeaderView {
    static func height(for subtitle: String?, width: CGFloat) -> CGFloat {
        guard let subtitle else {
            return Constants.height
        }

        let textWidth = width - 2 * UIConstants.horizontalInset
        let titleHeight = UILabel.Style.semiboldFootnoteSecondary.font.lineHeight
        let subtitleHeight = subtitle.estimateHeight(for: UILabel.Style.caption1Secondary.font, width: textWidth)

        return Constants.topInset + ceil(titleHeight) + Constants.subtitleSpacing + ceil(subtitleHeight)
            + Constants.bottomInset
    }

    enum Constants {
        static let height: CGFloat = 30
        static let topInset: CGFloat = 9.5
        static let subtitleSpacing: CGFloat = 3
        static let bottomInset: CGFloat = 5
    }
}
