import UIKit

extension SwapConfirmViewController {
    func setupExchangerHandlers() {
        rootView.termsView.consentView.onCheckboxToggle = { [weak self] in
            self?.presenter.toggleExchangerTerms()
        }

        rootView.termsView.consentView.onLinkTap = { [weak self] _ in
            self?.presenter.showExchangerTerms()
        }
    }

    func didReceiveExchanger(viewModel: SwapReviewExchangerViewModel?) {
        rootView.bind(exchangerViewModel: viewModel)
    }

    func didReceiveExchangerTerms(viewModel: SwapReviewTermsViewModel?) {
        rootView.bind(termsViewModel: viewModel)
    }

    func didReceiveExchangerRefusal(message: String?) {
        rootView.bind(refusalMessage: message)
    }
}
