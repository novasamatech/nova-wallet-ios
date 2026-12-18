import UIKit

final class SwapRouteDetailsItemView: GenericBorderedView<SwapRouteDetailsItemContent> {
    override init(frame: CGRect) {
        super.init(frame: frame)

        configure()
    }

    private func configure() {
        contentInsets = Constants.contentInsets
        backgroundView.fillColor = R.color.colorBlockBackground()!
        backgroundView.highlightedFillColor = R.color.colorBlockBackground()!
        backgroundView.strokeColor = R.color.colorContainerBorder()!
        backgroundView.highlightedStrokeColor = R.color.colorContainerBorder()!
        backgroundView.strokeWidth = Constants.borderWidth
        backgroundView.cornerRadius = Constants.cornerRadius
    }
}

private extension SwapRouteDetailsItemView {
    enum Constants {
        static let contentInsets = UIEdgeInsets(top: 14, left: 16, bottom: 16, right: 16)
        static let borderWidth: CGFloat = 1
        static let cornerRadius: CGFloat = 16
    }
}

final class SwapRouteDetailsItemContent: GenericMultiValueView<
    GenericPairValueView<
        RouteView<AssetAmountRouteItemView, SwapRouteSeparatorView>,
        GenericPairValueView<UILabel, RouteView<LabelRouteItemView, SwapRouteSeparatorView>>
    >
> {
    var titleLabel: UILabel { valueTop }

    var amountView: RouteView<AssetAmountRouteItemView, SwapRouteSeparatorView> { valueBottom.fView }

    var feeView: UILabel { valueBottom.sView.fView }

    var networkView: RouteView<LabelRouteItemView, SwapRouteSeparatorView> { valueBottom.sView.sView }

    override init(frame: CGRect) {
        super.init(frame: frame)

        configure()
    }

    private func configure() {
        titleLabel.textColor = R.color.colorTextPrimary()
        titleLabel.font = .regularCallout
        titleLabel.textAlignment = .left

        feeView.apply(style: .footnoteSecondary)
        feeView.numberOfLines = 0
        feeView.setContentCompressionResistancePriority(.low, for: .horizontal)

        spacing = 10
        valueBottom.setVerticalAndSpacing(10)
        valueBottom.sView.setHorizontalAndSpacing(8)
        valueBottom.sView.stackView.alignment = .center
    }

    private func configureAmountItemsConstraints(_ items: [AssetAmountRouteItemView]) {
        items.forEach { item in
            item.stackView.alignment = .center
            item.amountLabel.numberOfLines = 0
            let priority: UILayoutPriority = item === items.last ? .low : .high
            item.amountLabel.setContentHuggingPriority(priority, for: .horizontal)
            item.amountLabel.setContentCompressionResistancePriority(priority, for: .horizontal)
        }
    }

    private func configureAmountSeparatorConstraints(_ separators: [SwapRouteSeparatorView]) {
        separators.forEach { separator in
            separator.contentMode = .center
            separator.setContentHuggingPriority(.required, for: .horizontal)
            separator.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
    }

    private func configureNetworkSeparatorConstraints(_ separators: [SwapRouteSeparatorView]) {
        separators.forEach { separator in
            separator.contentMode = .scaleAspectFit

            separator.snp.remakeConstraints { make in
                make.width.equalTo(12)
            }
        }
    }

    func bind(viewModel: ViewModel) {
        titleLabel.text = viewModel.type

        amountView.bind(
            items: viewModel.amountItems,
            itemStyle: AssetAmountRouteItemView.Style(
                imageSize: 24,
                amountStyle: .semiboldCalloutPrimary,
                spacing: 6
            ),
            separatorStyle: R.image.iconForward()
        )

        feeView.text = viewModel.fee

        networkView.bind(
            items: viewModel.networkItems,
            itemStyle: .footnoteSecondary,
            separatorStyle: R.image.iconForward()
        )

        configureAmountItemsConstraints(amountView.getItems())
        configureAmountSeparatorConstraints(amountView.getSeparators())
        networkView.getItems().forEach { item in
            item.setContentHuggingPriority(.high, for: .horizontal)
            item.setContentCompressionResistancePriority(.high, for: .horizontal)
        }
        configureNetworkSeparatorConstraints(networkView.getSeparators())
    }
}

extension SwapRouteDetailsItemContent {
    struct ViewModel {
        let type: String
        let amountItems: [AssetAmountRouteItemView.ViewModel]
        let fee: String
        let networkItems: [LabelRouteItemView.ViewModel]
    }
}
