import UIKit
import UIKit_iOS

final class SwapReviewRecipientHeaderCell: RowView<LoadableIconDetailsView>, StackTableViewCellProtocol {
    convenience init() {
        self.init(frame: .zero)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)

        backgroundColor = .clear
        borderView.strokeWidth = 0
        isUserInteractionEnabled = false

        rowContentView.iconWidth = SwapReviewDetailsConstants.accountIconSize
        rowContentView.spacing = SwapReviewDetailsConstants.accountIconSpacing
        rowContentView.imageView.snp.makeConstraints { $0.height.equalTo(rowContentView.iconWidth) }
        rowContentView.detailsLabel.apply(style: .semiboldCaps1Accent)
        rowContentView.detailsLabel.numberOfLines = 1
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func bind(title: String, iconViewModel: ImageViewModelProtocol?) {
        rowContentView.bind(viewModel: StackCellViewModel(details: title, imageViewModel: iconViewModel))
    }
}

final class SwapReviewRecipientCell: SwapReviewDetailsCell<LoadableGenericIconDetailsView<MultiValueView>> {
    private var accountView: MultiValueView { valueContentView.detailsView }

    override func configure() {
        super.configure()

        showsInfo = false
        isUserInteractionEnabled = false

        valueContentView.iconWidth = SwapReviewDetailsConstants.accountIconSize
        valueContentView.spacing = SwapReviewDetailsConstants.accountIconSpacing
        valueContentView.imageView.contentMode = .scaleAspectFit
        valueContentView.imageView.snp.remakeConstraints {
            // The stack collapses the icon to zero width when the wallet has no image.
            $0.width.equalTo(valueContentView.iconWidth).priority(UILayoutPriority.required.rawValue - 1)
            $0.height.equalTo(valueContentView.iconWidth)
        }

        accountView.valueTop.apply(style: .footnotePrimary)
        accountView.valueTop.textAlignment = .right
        accountView.valueBottom.apply(style: .caption1Secondary)
        accountView.valueBottom.textAlignment = .right
    }

    func bind(viewModel: WalletAccountViewModel) {
        valueContentView.imageView.isHidden = viewModel.walletIcon == nil
        valueContentView.bind(imageViewModel: viewModel.walletIcon)
        accountView.bind(topValue: viewModel.walletName ?? "", bottomValue: viewModel.address.truncated)
    }
}

final class SwapReviewTermsView: UIView {
    let consentView = LegalConsentView()

    override init(frame: CGRect) {
        super.init(frame: frame)

        consentView.textView.textContainerInset = Constants.textInsets

        addSubview(consentView)
        consentView.snp.makeConstraints {
            $0.edges.equalToSuperview().inset(Constants.insets)
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private extension SwapReviewTermsView {
    enum Constants {
        static let insets = UIEdgeInsets(top: 0, left: 4, bottom: 0, right: 0)
        static let textInsets = UIEdgeInsets(top: 3, left: 0, bottom: 0, right: 0)
    }
}

extension StackTableView {
    static func createSwapReviewRecipientCard() -> StackTableView {
        let view = createSwapReviewCard()
        view.strokeColor = R.color.colorActiveBorder()!
        view.highlightedStrokeColor = R.color.colorActiveBorder()!
        view.contentInsets = SwapReviewRecipientCardConstants.insets
        return view
    }
}

enum SwapReviewRecipientCardConstants {
    static let insets = UIEdgeInsets(top: 5, left: 13, bottom: 1, right: 13)
    static let headerHeight: CGFloat = 26
    static let recipientHeight: CGFloat = 40
}
