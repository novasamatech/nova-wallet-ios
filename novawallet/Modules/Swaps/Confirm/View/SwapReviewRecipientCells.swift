import UIKit
import UIKit_iOS

final class SwapReviewRecipientHeaderCell: RowView<IconDetailsView>, StackTableViewCellProtocol {
    var titleLabel: UILabel { rowContentView.detailsLabel }
    var iconView: UIImageView { rowContentView.imageView }

    private var iconViewModel: ImageViewModelProtocol?

    convenience init() {
        self.init(frame: .zero)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)

        configure()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func bind(title: String, iconViewModel: ImageViewModelProtocol?) {
        self.iconViewModel?.cancel(on: iconView)
        self.iconViewModel = iconViewModel

        titleLabel.text = title
        iconView.image = nil

        iconViewModel?.loadImage(
            on: iconView,
            targetSize: CGSize(width: Constants.iconSize, height: Constants.iconSize),
            animated: true
        )
    }
}

private extension SwapReviewRecipientHeaderCell {
    func configure() {
        backgroundColor = .clear
        borderView.strokeWidth = 0
        isUserInteractionEnabled = false

        rowContentView.mode = .iconDetails
        rowContentView.iconWidth = Constants.iconSize
        rowContentView.spacing = Constants.iconSpacing
        titleLabel.apply(style: .semiboldCaps1Accent)
        titleLabel.numberOfLines = 1
    }

    enum Constants {
        static let iconSize: CGFloat = 16
        static let iconSpacing: CGFloat = 8
    }
}

final class SwapReviewRecipientCell: SwapReviewDetailsCell<GenericPairValueView<UIImageView, MultiValueView>> {
    var iconView: UIImageView { valueContentView.fView }
    var accountView: MultiValueView { valueContentView.sView }

    private var iconViewModel: ImageViewModelProtocol?

    override func configure() {
        super.configure()

        showsInfo = false
        isUserInteractionEnabled = false

        valueContentView.makeHorizontal()
        valueContentView.spacing = SwapReviewDetailsConstants.accountIconSpacing
        valueContentView.stackView.alignment = .center

        iconView.contentMode = .scaleAspectFit
        iconView.snp.makeConstraints {
            $0.size.equalTo(SwapReviewDetailsConstants.accountIconSize)
        }

        accountView.valueTop.apply(style: .footnotePrimary)
        accountView.valueTop.textAlignment = .right
        accountView.valueBottom.apply(style: .caption1Secondary)
        accountView.valueBottom.textAlignment = .right
    }

    func bind(viewModel: WalletAccountViewModel) {
        iconViewModel?.cancel(on: iconView)
        iconViewModel = viewModel.walletIcon

        iconView.image = nil
        iconView.isHidden = viewModel.walletIcon == nil

        let size = SwapReviewDetailsConstants.accountIconSize

        viewModel.walletIcon?.loadImage(
            on: iconView,
            targetSize: CGSize(width: size, height: size),
            animated: true
        )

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
