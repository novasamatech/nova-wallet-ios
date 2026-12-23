import UIKit

final class SwapExecutionView: UIView {
    let progressView = OperationExecutionProgressView()

    let resultTileView = SwapExecutionResultTileView()

    let titleLabel: UILabel = .create {
        $0.textAlignment = .center
        $0.numberOfLines = 0
    }

    let amountLabel: UILabel = .create {
        $0.apply(style: .boldLargePrimary)
        $0.textAlignment = .center
        $0.numberOfLines = 1
        $0.adjustsFontSizeToFitWidth = true
        $0.minimumScaleFactor = Constants.amountMinimumScale
    }

    let detailsLabel: UILabel = .create {
        $0.textAlignment = .center
        $0.numberOfLines = 0
    }

    let operationsView: UIView = .create {
        $0.backgroundColor = R.color.colorBlockBackground()
        $0.layer.cornerRadius = Constants.operationsCornerRadius
        $0.layer.borderWidth = Constants.operationsBorderWidth
        $0.layer.borderColor = R.color.colorContainerBorder()?.cgColor
    }

    let operationsLabel: UILabel = .create {
        $0.apply(style: .regularSubhedlineSecondary)
        $0.textAlignment = .center
        $0.numberOfLines = 0
    }

    let alertView: InlineAlertView = .create { view in
        view.apply(style: .warning)
        view.isHidden = true
    }

    private lazy var progressContainer = UIView.vStack(alignment: .center, [progressView])
    private lazy var resultTileContainer = UIView.vStack(alignment: .center, [resultTileView])

    private lazy var stackView = UIView.vStack(
        alignment: .fill,
        [progressContainer, resultTileContainer, titleLabel, amountLabel, detailsLabel, operationsView, alertView]
    )

    override init(frame: CGRect) {
        super.init(frame: frame)

        addSubview(stackView)
        stackView.snp.makeConstraints { $0.edges.equalToSuperview() }

        operationsView.addSubview(operationsLabel)
        operationsLabel.snp.makeConstraints { $0.edges.equalToSuperview().inset(Constants.operationsInsets) }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func bind(viewModel: SwapExecutionViewModel, locale: Locale) {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable

        switch viewModel {
        case let .inProgress(inProgress):
            progressView.bind(viewModel: .inProgress(inProgress.remainedTimeViewModel))

            applyInProgressLayout()
            applyAlert(nil)

            titleLabel.text = strings.swapsExecutionDontCloseApp()
            detailsLabel.text = inProgress.currentOperation
            operationsLabel.text = inProgress.details
        case let .completed(completed):
            applyFinishedLayout(isSuccess: true)

            titleLabel.text = strings.transactionStatusCompleted()
            amountLabel.text = completed.amount
            detailsLabel.text = completed.time
        case let .failed(failed):
            applyFinishedLayout(isSuccess: false)
            applyMessage(failed.message, isNegative: true)

            titleLabel.text = strings.transactionStatusFailed()
            detailsLabel.text = failed.time
        case let .waiting(waiting):
            progressView.bind(viewModel: .waiting)

            applyInProgressLayout()
            applyAlert(waiting.alert)

            if waiting.isStatusUnavailable {
                detailsLabel.apply(style: .init(textColor: R.color.colorTextWarning(), font: .semiBoldBody))
            }

            titleLabel.text = strings.swapsExecutionCanCloseScreen()
            detailsLabel.text = waiting.currentStage
            operationsLabel.text = waiting.details
        case let .exchangeOutcome(outcome):
            bind(outcome: outcome, locale: locale)
        }
    }

    func updateProgress(remainedTime: UInt) {
        progressView.updateProgress(remainedTime: remainedTime)
    }

    func updateAnimationOnAppear() {
        progressView.updateAnimationOnAppear()
    }
}

private extension SwapExecutionView {
    func bind(outcome: SwapExecutionViewModel.ExchangeOutcome, locale: Locale) {
        applyFinishedLayout(isSuccess: false)
        resultTileView.bind(outcome: outcome.status)
        titleLabel.text = SwapOperationStatusViewModel(status: outcome.status, locale: locale).title

        switch outcome.status {
        case .refunded:
            titleLabel.apply(style: .boldTitle1Primary)
        case .onHold:
            titleLabel.apply(style: .init(textColor: R.color.colorTextWarning()!, font: .boldTitle1))
        case .failed, .expired, .pending, .completed, .resultUnknown, .statusUnavailable:
            break
        }

        detailsLabel.text = outcome.time

        applyMessage(outcome.message, isNegative: outcome.status == .failed)
    }

    func applyMessage(_ message: String?, isNegative: Bool) {
        guard let message else {
            return
        }

        operationsView.isHidden = false
        operationsView.backgroundColor = isNegative
            ? R.color.colorErrorBlockBackground()
            : R.color.colorBlockBackground()
        operationsLabel.text = message
        operationsLabel.apply(style: isNegative ? .regularSubhedlinePrimary : .regularSubhedlineSecondary)
        stackView.setCustomSpacing(Constants.messageSpacing, after: detailsLabel)
    }

    func applyAlert(_ alert: String?) {
        alertView.contentView.detailsLabel.text = alert
        alertView.isHidden = alert == nil
    }

    func applyInProgressLayout() {
        progressContainer.isHidden = false
        resultTileContainer.isHidden = true
        amountLabel.isHidden = true
        operationsView.isHidden = false
        operationsView.backgroundColor = R.color.colorBlockBackground()
        operationsLabel.apply(style: .regularSubhedlineSecondary)

        titleLabel.apply(style: .boldTitle1Primary)
        detailsLabel.apply(style: .semiboldBodyButtonAccent)

        stackView.setCustomSpacing(Constants.inProgressIconSpacing, after: progressContainer)
        stackView.setCustomSpacing(Constants.inProgressTitleSpacing, after: titleLabel)
        stackView.setCustomSpacing(Constants.inProgressDetailsSpacing, after: detailsLabel)
        stackView.setCustomSpacing(Constants.alertSpacing, after: operationsView)
    }

    func applyFinishedLayout(isSuccess: Bool) {
        alertView.isHidden = true
        progressContainer.isHidden = true
        resultTileContainer.isHidden = false
        amountLabel.isHidden = !isSuccess
        operationsView.isHidden = true

        progressView.bind(viewModel: isSuccess ? .completed : .failed)
        resultTileView.bind(isSuccess: isSuccess)

        titleLabel.apply(style: isSuccess ? .boldTitle1Positive : .boldTitle1Negative)
        detailsLabel.apply(style: .semiboldBodySecondary)

        stackView.setCustomSpacing(Constants.finishedIconSpacing, after: resultTileContainer)
        stackView.setCustomSpacing(
            isSuccess ? Constants.completedTitleSpacing : Constants.failedTitleSpacing,
            after: titleLabel
        )
        stackView.setCustomSpacing(Constants.completedAmountSpacing, after: amountLabel)
    }
}

extension SwapExecutionView {
    enum Constants {
        static let amountMinimumScale: CGFloat = 0.5
        static let operationsInsets = UIEdgeInsets(top: 15, left: 16, bottom: 15, right: 16)
        static let operationsCornerRadius: CGFloat = 12
        static let operationsBorderWidth: CGFloat = 1
        static let inProgressIconSpacing: CGFloat = 10
        static let inProgressTitleSpacing: CGFloat = 10
        static let inProgressDetailsSpacing: CGFloat = 10
        static let finishedIconSpacing: CGFloat = 6
        static let completedTitleSpacing: CGFloat = 3
        static let failedTitleSpacing: CGFloat = 6
        static let completedAmountSpacing: CGFloat = 2
        static let messageSpacing: CGFloat = 16
        static let alertSpacing: CGFloat = 16
    }
}
