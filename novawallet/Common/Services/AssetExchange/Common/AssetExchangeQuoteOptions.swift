import Foundation

enum AssetExchangeQuoteScope: Equatable {
    case automatic
    case onChain

    static func requoting(_ quote: AssetExchangeQuote?) -> AssetExchangeQuoteScope {
        quote?.hasExchangeOperation == true ? .automatic : .onChain
    }
}

struct AssetExchangeQuoteOptions: Equatable {
    var scope: AssetExchangeQuoteScope = .automatic
}
