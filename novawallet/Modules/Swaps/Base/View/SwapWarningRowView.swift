import UIKit

final class SwapWarningRowView: UIView {
    let detailsView: IconDetailsView = .create {
        $0.mode = .iconDetails
        $0.iconWidth = Constants.iconSize
        $0.spacing = Constants.iconSpacing
        $0.stackView.alignment = .top
        $0.imageView.image = R.image.iconInfoFilled()?.tinted(with: R.color.colorIconSecondary()!)
        $0.detailsLabel.apply(style: .footnoteSecondary)
        $0.detailsLabel.numberOfLines = 0
    }

    init(insets: UIEdgeInsets) {
        super.init(frame: .zero)

        isHidden = true

        addSubview(detailsView)
        detailsView.snp.makeConstraints {
            $0.edges.equalToSuperview().inset(insets)
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func bind(text: String?) {
        detailsView.detailsLabel.text = text
        isHidden = text == nil
    }
}

private extension SwapWarningRowView {
    enum Constants {
        static let iconSize: CGFloat = 16
        static let iconSpacing: CGFloat = 8
    }
}
