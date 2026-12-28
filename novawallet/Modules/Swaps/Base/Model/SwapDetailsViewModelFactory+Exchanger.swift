import UIKit

extension AssetExchangeQuote {
    var hasOnChainSwapOperation: Bool {
        metaOperations.contains { $0.label == .swap }
    }
}

extension SwapDetailsViewModelFactory {
    func exchangerViewModel(
        quote: AssetExchangeQuote,
        receiveChain: ChainModel,
        recipient: MetaChainAccountResponse?,
        locale: Locale
    ) -> SwapReviewExchangerViewModel {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable
        let details = quote.exchangerDetails

        return SwapReviewExchangerViewModel(
            receiveTitle: strings.swapsExchangerReceiveOn(receiveChain.name).uppercased(with: locale),
            networkIcon: ImageViewModelFactory.createChainIconOrDefault(from: receiveChain.icon),
            recipient: recipient.flatMap { walletViewModel(metaAccountResponse: $0) },
            showsExecutionTime: details?.durationMinutes != nil,
            showsSlippage: quote.hasOnChainSwapOperation,
            warning: details?.warning
        )
    }

    func exchangerTermsViewModel(isAccepted: Bool, termsURL: URL, locale: Locale) -> SwapReviewTermsViewModel {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable
        let linkTitle = strings.swapsExchangerTermsLink()
        let text = strings.swapsExchangerTermsAgreement(linkTitle)

        let agreement = NSMutableAttributedString(
            string: text,
            attributes: [
                .font: UIFont.regularFootnote,
                .foregroundColor: R.color.colorTextPrimary()!
            ]
        )

        let linkRange = (text as NSString).range(of: linkTitle)

        if linkRange.location != NSNotFound {
            agreement.addAttributes(
                [
                    .foregroundColor: R.color.colorButtonTextAccent()!,
                    .link: termsURL
                ],
                range: linkRange
            )
        }

        return SwapReviewTermsViewModel(agreement: agreement, isAccepted: isAccepted)
    }
}
