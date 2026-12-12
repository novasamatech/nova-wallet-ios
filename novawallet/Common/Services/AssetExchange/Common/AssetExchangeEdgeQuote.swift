import Foundation

enum AssetExchangeQuoteDetails: Equatable {
    case exchanger(ExchangerQuote)
}

struct AssetExchangeEdgeQuote {
    let amount: Balance
    let details: AssetExchangeQuoteDetails?
}
