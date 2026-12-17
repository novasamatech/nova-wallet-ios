import Foundation

extension SwapConfirmPresenter {
    func provideExchangerViewModels() {
        guard let quote, quote.hasExchangeOperation else {
            view?.didReceiveExchanger(viewModel: nil)
            view?.didReceiveExchangerTerms(viewModel: nil)
            view?.didReceiveExchangerRefusal(message: nil)
            return
        }

        let receiveChain = initState.chainAssetOut.chain

        let viewModel = viewModelFactory.exchangerViewModel(
            quote: quote,
            receiveChain: receiveChain,
            recipient: selectedWallet.fetchMetaChainAccount(for: receiveChain.accountRequest()),
            locale: selectedLocale
        )

        view?.didReceiveExchanger(viewModel: viewModel)

        provideExchangerTermsViewModel()
        provideExchangerRefusalViewModel()
    }

    func estimatingExchangerAmount(_ viewModel: SwapAssetAmountViewModel) -> SwapAssetAmountViewModel {
        guard quote?.hasExchangeOperation == true else {
            return viewModel
        }

        return SwapAssetAmountViewModel(
            imageViewModel: viewModel.imageViewModel,
            hub: viewModel.hub,
            amount: viewModel.amount.approximatelyEqual(),
            price: viewModel.price
        )
    }

    func adoptsReviewRequote(_ result: Result<AssetExchangeQuote, Error>) -> Bool {
        guard let reviewedPair = quote?.exchangerPair else {
            return true
        }

        if case let .success(fresh) = result, fresh.exchangerPair == reviewedPair {
            return true
        }

        if case let .failure(error as ExchangerQuoteError) = result, error == .regionRefused {
            applyExchangerRegionRefusal()
        } else {
            returnToForm()
        }

        return false
    }

    func returnToForm() {
        view?.didReceiveStartLoading()
        wireframe.returnToForm(from: view)
    }

    func handleConfirmationStop(_ problem: DataValidationProblem) {
        if case .asyncProcess = problem, quote?.hasExchangeOperation == true {
            return
        }

        view?.didReceiveStopLoading()
    }

    func applyExchangerRegionRefusal() {
        exchangerState.markRegionRefused()

        view?.didReceiveStopLoading()

        provideExchangerTermsViewModel()
        provideExchangerRefusalViewModel()
    }

    func presentExchangerStop(_ error: ExchangerQuoteError, retryAction: @escaping () -> Void) {
        wireframe.presentExchangerStop(
            message: viewModelFactory.exchangerLimitText(
                for: error,
                payChainAsset: initState.chainAssetIn,
                locale: selectedLocale
            ),
            from: view,
            locale: selectedLocale,
            retryAction: retryAction
        )
    }

    func claimExchangerSubmission(for quote: AssetExchangeQuote) -> Bool {
        guard quote.hasExchangeOperation else {
            return true
        }

        guard !exchangerState.hasSubmitted else {
            return false
        }

        guard exchangerDependencies.settingsManager.exchangerTermsAccepted else {
            view?.didReceiveStopLoading()
            exchangerState.showsTerms = true
            provideExchangerTermsViewModel()
            return false
        }

        exchangerState.markSubmitted()

        return true
    }

    func canSignExchangerDeposit() -> DataValidating {
        let isWatchOnly = selectedWallet.type == .watchOnly

        return ErrorConditionViolation(onError: { [weak self] in
            guard let self, let view else {
                return
            }

            wireframe.presentNoSigningView(from: view, completion: {})
        }, preservesCondition: {
            !isWatchOnly
        })
    }

    func toggleExchangerTerms() {
        exchangerDependencies.settingsManager.exchangerTermsAccepted.toggle()

        if !exchangerDependencies.settingsManager.exchangerTermsAccepted, invalidateValidation() {
            view?.didReceiveStopLoading()
        }

        provideExchangerTermsViewModel()
    }

    func showExchangerTerms() {
        guard let view else {
            return
        }

        wireframe.showWeb(url: exchangerDependencies.termsURL, from: view, style: .automatic)
    }
}

private extension SwapConfirmPresenter {
    func provideExchangerTermsViewModel() {
        guard exchangerState.showsTerms, !exchangerState.isRegionRefused else {
            view?.didReceiveExchangerTerms(viewModel: nil)
            return
        }

        let viewModel = viewModelFactory.exchangerTermsViewModel(
            isAccepted: exchangerDependencies.settingsManager.exchangerTermsAccepted,
            termsURL: exchangerDependencies.termsURL,
            locale: selectedLocale
        )

        view?.didReceiveExchangerTerms(viewModel: viewModel)
    }

    func provideExchangerRefusalViewModel() {
        let strings = R.string(preferredLanguages: selectedLocale.rLanguages).localizable
        let message = exchangerState.isRegionRefused ? strings.swapsExchangerRegionUnavailableReview() : nil

        view?.didReceiveExchangerRefusal(message: message)
    }
}
