import UIKit
import UIKit_iOS

final class SwapExecutionViewLayout: ScrollableContainerLayoutView {
    let closeButton = RoundedButton.swapCloseButton()

    let titleLabel: UILabel = .create {
        $0.apply(style: .semiboldBodyPrimary)
        $0.textAlignment = .center
    }

    let statusView = SwapExecutionView()

    let pairsView = SwapReviewPairView()

    let foldedStepsView: SwapExecutionStepsView = .create {
        $0.isHidden = true
    }

    let stepsView: SwapExecutionStepsView = .create {
        $0.isHidden = true
    }

    let detailsView = SwapExecutionDetailsView()

    var rateCell: SwapReviewTextCell {
        detailsView.rateCell
    }

    var routeCell: SwapReviewRouteCell {
        detailsView.routeCell
    }

    var totalFeeCell: SwapReviewTextCell {
        detailsView.totalFeeCell
    }

    let actionsView = UIView.hStack(
        distribution: .fillEqually,
        spacing: Constants.actionsSpacing,
        []
    )

    let footerLabel: UILabel = .create {
        $0.apply(style: .caption1Secondary)
        $0.textAlignment = .center
        $0.numberOfLines = 0
        $0.isHidden = true
    }

    private var actionButtons: [TriangularedButton] = []

    func setupCompletedButtons(
        for locale: Locale,
        viewAssetTitle: String?
    ) -> (done: TriangularedButton, viewAsset: TriangularedButton?) {
        removeActionButtons()

        let viewAssetButton = viewAssetTitle.map { addActionButton(title: $0, isPrimary: false) }

        let doneButton = addActionButton(
            title: R.string(preferredLanguages: locale.rLanguages).localizable.commonDone(),
            isPrimary: true
        )

        return (doneButton, viewAssetButton)
    }

    func setupTryAgainButton(for locale: Locale) -> TriangularedButton {
        removeActionButtons()

        return addActionButton(
            title: R.string(preferredLanguages: locale.rLanguages).localizable.commonTryAgain(),
            isPrimary: true
        )
    }

    func setupWaitingCloseButton(for locale: Locale) -> TriangularedButton {
        removeActionButtons()

        let strings = R.string(preferredLanguages: locale.rLanguages).localizable

        footerLabel.text = strings.swapsExecutionFollowInHistory()
        footerLabel.isHidden = false

        return addActionButton(title: strings.commonClose(), isPrimary: false)
    }

    func setupSupportButton(for locale: Locale) -> TriangularedButton {
        removeActionButtons()

        return addActionButton(
            title: R.string(preferredLanguages: locale.rLanguages).localizable.swapsExchangeContactSupport(),
            isPrimary: true
        )
    }

    func setFinished(isSuccess: Bool) {
        closeButton.isHidden = false
        titleLabel.isHidden = true
        stackView.layoutMargins.top = isSuccess ? Constants.contentInsets.top : Constants.failedTopInset
    }

    func setRunning() {
        closeButton.isHidden = true
        titleLabel.isHidden = false
        stackView.layoutMargins.top = Constants.contentInsets.top
    }

    func setup(locale: Locale) {
        titleLabel.text = R.string(preferredLanguages: locale.rLanguages).localizable.commonSwapTitle()
        detailsView.setup(locale: locale)
    }

    override func setupStyle() {
        backgroundColor = R.color.colorSecondaryScreenBackground()
    }

    override func setupLayout() {
        insertSwapBackground()

        addSubview(containerView)
        containerView.snp.makeConstraints { make in
            make.top.equalTo(safeAreaLayoutGuide).inset(Constants.headerHeight)
            make.leading.trailing.bottom.equalToSuperview()
        }

        stackView.layoutMargins = Constants.contentInsets

        addArrangedSubview(statusView, spacingAfter: Constants.statusSpacing)
        pairsView.showArrowCutout()
        addArrangedSubview(pairsView, spacingAfter: Constants.sectionSpacing)
        addArrangedSubview(foldedStepsView, spacingAfter: Constants.sectionSpacing)
        addArrangedSubview(stepsView, spacingAfter: Constants.sectionSpacing)
        addArrangedSubview(detailsView)

        closeButton.isHidden = true
        addSubview(closeButton)
        closeButton.snp.makeConstraints { make in
            make.top.equalTo(safeAreaLayoutGuide).inset(Constants.closeTopInset)
            make.leading.equalToSuperview().inset(UIConstants.horizontalInset)
        }

        addSubview(titleLabel)
        titleLabel.snp.makeConstraints { make in
            make.centerX.equalToSuperview()
            make.centerY.equalTo(closeButton)
            make.leading.greaterThanOrEqualTo(closeButton.snp.trailing)
        }

        addSubview(actionsView)
        actionsView.snp.makeConstraints { make in
            make.leading.trailing.equalToSuperview().inset(UIConstants.horizontalInset)
            make.bottom.equalTo(safeAreaLayoutGuide).inset(UIConstants.actionBottomInset)
            make.height.equalTo(UIConstants.actionHeight)
        }

        addSubview(footerLabel)
        footerLabel.snp.makeConstraints { make in
            make.leading.trailing.equalToSuperview().inset(UIConstants.horizontalInset)
            make.bottom.equalTo(actionsView.snp.top).offset(-Constants.footerSpacing)
        }
    }
}

private extension SwapExecutionViewLayout {
    func removeActionButtons() {
        actionButtons.forEach { $0.removeFromSuperview() }
        actionButtons = []
        footerLabel.isHidden = true
    }

    func addActionButton(title: String, isPrimary: Bool) -> TriangularedButton {
        let button = TriangularedButton()

        if isPrimary {
            button.applyDefaultStyle()
        } else {
            button.applySecondaryDefaultStyle()
        }

        button.setTitle(title)

        actionsView.addArrangedSubview(button)

        actionButtons.append(button)

        let footerHeight = footerLabel.isHidden ? 0 : Constants.footerReservedHeight

        containerView.scrollBottomOffset = safeAreaInsets.bottom + UIConstants.actionBottomInset +
            UIConstants.actionHeight + Constants.sectionSpacing + footerHeight

        return button
    }
}

extension SwapExecutionViewLayout {
    enum Constants {
        static let headerHeight = SwapCloseButtonConstants.size + closeTopInset
        static let contentInsets = UIEdgeInsets(top: 14, left: 16, bottom: 0, right: 16)
        static let failedTopInset: CGFloat = 6
        static let statusSpacing: CGFloat = 16
        static let sectionSpacing: CGFloat = 12
        static let closeTopInset: CGFloat = 7
        static let actionsSpacing: CGFloat = 12
        static let footerSpacing: CGFloat = 16
        static let footerReservedHeight: CGFloat = 40
    }
}
