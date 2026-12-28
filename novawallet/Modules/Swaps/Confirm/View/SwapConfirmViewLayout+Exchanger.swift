import UIKit

extension SwapConfirmViewLayout {
    func setupExchangerLayout() {
        addArrangedSubview(recipientTableView, spacingAfter: ExchangerConstants.recipientSpacing)
        recipientTableView.addArrangedSubview(recipientHeaderCell)
        recipientTableView.addArrangedSubview(recipientCell)
        recipientTableView.setCustomHeight(SwapReviewRecipientCardConstants.headerHeight, at: 0)
        recipientTableView.setCustomHeight(SwapReviewRecipientCardConstants.recipientHeight, at: 1)

        addArrangedSubview(termsView, spacingAfter: ExchangerConstants.termsSpacing)
    }

    func bind(exchangerViewModel viewModel: SwapReviewExchangerViewModel?) {
        let isExchanger = viewModel != nil

        slippageCell.isHidden = isExchanger && viewModel?.showsSlippage != true
        detailsTableView.insertArranged(view: slippageCell, after: isExchanger ? execTimeCell : rateCell)
        execTimeCell.isHidden = isExchanger && viewModel?.showsExecutionTime != true
        exchangerWarningRow.bind(text: viewModel?.warning)
        recipientTableView.isHidden = viewModel?.recipient == nil

        guard let viewModel, let recipient = viewModel.recipient else {
            return
        }

        recipientHeaderCell.bind(title: viewModel.receiveTitle, iconViewModel: viewModel.networkIcon)
        recipientCell.bind(viewModel: recipient)
    }

    func bind(termsViewModel viewModel: SwapReviewTermsViewModel?) {
        termsView.isHidden = viewModel == nil

        if let viewModel {
            termsView.consentView.bind(agreement: viewModel.agreement)
            termsView.consentView.isChecked = viewModel.isAccepted
        }

        applyConfirmAvailability()
    }

    func bind(refusalMessage: String?) {
        stackView.setCustomSpacing(
            refusalMessage != nil ? ExchangerConstants.refusalSpacing : ExchangerConstants.recipientSpacing,
            after: recipientTableView
        )

        applyWarning(
            on: &refusalView,
            after: recipientTableView,
            text: refusalMessage,
            spacing: ExchangerConstants.refusalSpacing
        )

        applyConfirmAvailability()
    }
}

private extension SwapConfirmViewLayout {
    func applyConfirmAvailability() {
        let awaitsTerms = !termsView.isHidden && !termsView.consentView.isChecked
        let isConfirmAllowed = refusalView == nil && !awaitsTerms
        let actionButton = loadableActionView.actionButton

        if isConfirmAllowed {
            actionButton.applyEnabledStyle()
        } else {
            actionButton.applyDisabledStyle()
        }

        actionButton.isUserInteractionEnabled = isConfirmAllowed
    }

    enum ExchangerConstants {
        static let recipientSpacing: CGFloat = 16
        static let termsSpacing: CGFloat = 12
        static let refusalSpacing: CGFloat = 12
    }
}
