import SnapKit
import UIKit
import UIKit_iOS

final class SwapExecutionStepsView: UIView {
    let backgroundView: RoundedView = .create {
        $0.apply(style: .swapReviewCard)
    }

    let stackView: UIStackView = .create {
        $0.axis = .vertical
        $0.alignment = .fill
    }

    let summaryControl: UIControl = .create {
        $0.isHidden = true
    }

    let summaryRowView: SwapExecutionStepRowView = .create {
        $0.isUserInteractionEnabled = false
    }

    let chevronView: UIImageView = .create {
        $0.image = R.image.iconSmallArrowDown()?.tinted(with: R.color.colorIconSecondary()!)
        $0.contentMode = .scaleAspectFit
        $0.isUserInteractionEnabled = false
    }

    private(set) var rowViews: [SwapExecutionStepRowView] = []

    private var isExpanded = false
    private var isInBackground = UIApplication.shared.applicationState == .background

    var viewTransactionButton: RoundedButton? {
        rowViews.first { !$0.linkContainer.isHidden }?.viewTransactionButton
    }

    override init(frame: CGRect) {
        super.init(frame: frame)

        addSubview(backgroundView)
        backgroundView.snp.makeConstraints { $0.edges.equalToSuperview() }

        addSubview(stackView)
        stackView.snp.makeConstraints { $0.edges.equalToSuperview().inset(Constants.contentInsets) }

        setupSummary()

        let names = [UIApplication.willEnterForegroundNotification, UIApplication.didEnterBackgroundNotification]
        names.forEach {
            NotificationCenter.default.addObserver(self, selector: #selector(handleAppState), name: $0, object: nil)
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func bind(viewModel: [SwapExecutionStepViewModel], locale: Locale, summary: SwapExecutionStepViewModel? = nil) {
        while rowViews.count > viewModel.count {
            rowViews.removeLast().removeFromSuperview()
        }

        for (index, stepViewModel) in viewModel.enumerated() {
            if index == rowViews.count {
                let rowView = SwapExecutionStepRowView()
                stackView.addArrangedSubview(rowView)
                rowViews.append(rowView)
            }

            rowViews[index].bind(viewModel: stepViewModel, locale: locale)
            rowViews[index].separatorView.isHidden = index == viewModel.count - 1
        }

        summaryControl.isHidden = summary == nil

        if let summary {
            summaryRowView.bind(viewModel: summary, locale: locale)
        }

        applyExpansion()
    }
}

private extension SwapExecutionStepsView {
    func setupSummary() {
        summaryControl.addSubview(summaryRowView)
        summaryControl.addSubview(chevronView)

        chevronView.snp.makeConstraints {
            $0.trailing.equalToSuperview()
            $0.centerY.equalToSuperview()
            $0.size.equalTo(Constants.chevronSize)
        }

        summaryRowView.snp.makeConstraints {
            $0.leading.top.bottom.equalToSuperview()
            $0.trailing.equalTo(chevronView.snp.leading).offset(-Constants.chevronSpacing)
        }

        stackView.addArrangedSubview(summaryControl)

        summaryControl.addTarget(self, action: #selector(actionToggle), for: .touchUpInside)
    }

    @objc func actionToggle() {
        isExpanded.toggle()
        applyExpansion()
    }

    func applyExpansion() {
        let showsRows = summaryControl.isHidden || isExpanded

        rowViews.forEach { $0.isHidden = !showsRows }
        summaryRowView.separatorView.isHidden = !showsRows || rowViews.isEmpty
        chevronView.transform = isExpanded ? CGAffineTransform(rotationAngle: .pi) : .identity
        updateIndicators()
    }

    @objc func handleAppState(_ notification: Notification) {
        isInBackground = notification.name == UIApplication.didEnterBackgroundNotification
        updateIndicators()
    }

    func updateIndicators() {
        rowViews.forEach { $0.updateIndicator(isVisible: !isInBackground && !$0.isHidden) }
        summaryRowView.updateIndicator(isVisible: !isInBackground && !summaryControl.isHidden)
    }
}

extension SwapExecutionStepsView {
    enum Constants {
        static let contentInsets = UIEdgeInsets(top: 1, left: 13, bottom: 1, right: 13)
        static let chevronSize: CGFloat = 16
        static let chevronSpacing: CGFloat = 8
    }
}

final class SwapExecutionStepRowView: UIView {
    let markView = SwapExecutionStatusMarkView(
        size: Constants.markSize,
        iconSize: Constants.markIconSize
    )

    let numberView: BorderedLabelView = .create {
        $0.apply(style: .stepNumber)
        $0.backgroundView.cornerRadius = Constants.markSize / 2
        $0.titleLabel.textAlignment = .center
        $0.contentInsets = .zero
    }

    let activityIndicator = UIImageView(image: R.image.countdownTimerImage())

    let attentionView: BorderedLabelView = .create {
        $0.titleLabel.apply(style: .semiboldFootnoteWarning)
        $0.titleLabel.textAlignment = .center
        $0.titleLabel.text = "!"
        $0.backgroundView.fillColor = R.color.colorWarningBlockBackground()!
        $0.backgroundView.highlightedFillColor = R.color.colorWarningBlockBackground()!
        $0.backgroundView.cornerRadius = Constants.markSize / 2
        $0.contentInsets = .zero
    }

    let refundView = UIImageView(image: R.image.iconRefundMark())

    let titleLabel: UILabel = .create {
        $0.numberOfLines = 0
    }

    let timeLabel: UILabel = .create {
        $0.apply(style: .footnoteSecondary)
        $0.setContentHuggingPriority(.required, for: .horizontal)
        $0.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    let detailsLabel: UILabel = .create {
        $0.apply(style: .footnoteSecondary)
        $0.numberOfLines = 0
    }

    let fundsLocationLabel: UILabel = .create {
        $0.apply(style: .footnoteSecondary)
        $0.numberOfLines = 0
    }

    let viewTransactionButton: RoundedButton = .create {
        $0.applyIconStyle()
        $0.imageWithTitleView?.layoutType = .horizontalLabelFirst
        $0.imageWithTitleView?.spacingBetweenLabelAndIcon = Constants.linkIconSpacing
        $0.imageWithTitleView?.titleFont = .semiBoldSubheadline
        $0.imageWithTitleView?.titleColor = R.color.colorButtonTextAccent()
        $0.imageWithTitleView?.iconImage = R.image.iconAboutArrow()?.tinted(with: R.color.colorButtonTextAccent()!)
        $0.contentInsets = .zero
    }

    private(set) lazy var linkContainer = UIView.hStack([viewTransactionButton, UIView.spacer()])

    let separatorView: UIView = .create {
        $0.backgroundColor = R.color.colorContainerBorder()
    }

    private var textTrailingConstraint: Constraint?
    private var textBeforeTimeConstraint: Constraint?

    override init(frame: CGRect) {
        super.init(frame: frame)

        setupLayout()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateIndicator(isVisible: Bool) {
        let layer = activityIndicator.layer
        let key = Constants.animationKey

        if !isVisible || activityIndicator.isHidden {
            layer.removeAnimation(forKey: key)
        } else if layer.animation(forKey: key) == nil {
            layer.add(Constants.rotation, forKey: key)
        }
    }

    func bind(viewModel: SwapExecutionStepViewModel, locale: Locale) {
        titleLabel.text = viewModel.title
        applyTime(viewModel.time)
        titleLabel.apply(style: .regularSubhedlinePrimary)
        fundsLocationLabel.isHidden = true
        linkContainer.isHidden = true

        switch viewModel.status {
        case .done:
            applyMark(markView)
            markView.bind(isSuccess: true)
            applyDetails(viewModel.subtitle)
        case .inProgress:
            applyMark(activityIndicator)
            applyDetails(viewModel.subtitle)
        case let .failed(details, fundsLocation, canViewTransaction):
            applyMark(markView)
            markView.bind(isSuccess: false)
            titleLabel.apply(style: .init(textColor: R.color.colorTextNegative(), font: .regularSubheadline))
            applyDetails(details)
            fundsLocationLabel.text = fundsLocation
            fundsLocationLabel.isHidden = fundsLocation == nil
            linkContainer.isHidden = !canViewTransaction
            viewTransactionButton.imageWithTitleView?.title = R.string(
                preferredLanguages: locale.rLanguages
            ).localizable.swapsExecutionViewTransaction()
        case let .attention(details):
            applyMark(attentionView)
            applyDetails(details)
        case let .refunded(details):
            applyMark(refundView)
            applyDetails(details)
        case let .notRun(number):
            applyMark(numberView)
            numberView.titleLabel.text = number
            titleLabel.apply(style: .regularSubhedlineSecondary)
            applyDetails(viewModel.subtitle)
        }
    }
}

private extension SwapExecutionStepRowView {
    var markViews: [UIView] { [markView, numberView, activityIndicator, attentionView, refundView] }

    func applyMark(_ visibleView: UIView) {
        markViews.forEach { $0.isHidden = $0 !== visibleView }
    }

    func applyDetails(_ details: String?) {
        detailsLabel.text = details
        detailsLabel.isHidden = details == nil
    }

    func applyTime(_ time: String?) {
        timeLabel.text = time
        timeLabel.isHidden = time == nil

        if time != nil {
            textTrailingConstraint?.deactivate()
            textBeforeTimeConstraint?.activate()
        } else {
            textBeforeTimeConstraint?.deactivate()
            textTrailingConstraint?.activate()
        }
    }

    func setupLayout() {
        let textStack = UIView.vStack(
            spacing: Constants.textSpacing,
            [titleLabel, detailsLabel, fundsLocationLabel, linkContainer]
        )

        viewTransactionButton.snp.makeConstraints { $0.height.equalTo(Constants.linkHeight) }

        markViews.forEach { addSubview($0) }
        addSubview(textStack)
        addSubview(timeLabel)
        addSubview(separatorView)

        markView.snp.makeConstraints {
            $0.leading.equalToSuperview()
            $0.centerY.equalTo(textStack)
        }

        [numberView, activityIndicator, attentionView, refundView].forEach { view in
            view.snp.makeConstraints {
                $0.leading.equalToSuperview()
                $0.centerY.equalTo(textStack)
                $0.size.equalTo(Constants.markSize)
            }
        }

        timeLabel.snp.makeConstraints {
            $0.trailing.equalToSuperview()
            $0.centerY.equalTo(titleLabel)
        }

        textStack.snp.makeConstraints {
            $0.leading.equalToSuperview().inset(Constants.markSize + Constants.markSpacing)
            textTrailingConstraint = $0.trailing.equalToSuperview().constraint
            $0.top.bottom.equalToSuperview().inset(Constants.verticalInset)
        }

        textBeforeTimeConstraint = textStack.snp.prepareConstraints {
            $0.trailing.equalTo(timeLabel.snp.leading).offset(-Constants.markSpacing)
        }.first

        snp.makeConstraints { $0.height.greaterThanOrEqualTo(Constants.minHeight) }

        separatorView.snp.makeConstraints {
            $0.leading.trailing.bottom.equalToSuperview()
            $0.height.equalTo(Constants.separatorHeight)
        }
    }
}

extension SwapExecutionStepRowView {
    enum Constants {
        static let animationKey = "swapStepRotation"
        static let rotation = LoadingView().createAnimation()
        static let markSize: CGFloat = 24
        static let markIconSize: CGFloat = 14
        static let markSpacing: CGFloat = 12
        static let textSpacing: CGFloat = 2
        static let linkIconSpacing: CGFloat = 4
        static let linkHeight: CGFloat = 20
        static let verticalInset: CGFloat = 8
        static let minHeight: CGFloat = 52
        static let separatorHeight: CGFloat = 1
    }
}
