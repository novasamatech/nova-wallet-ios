import Foundation

struct SwapTokenSelectBalanceViewModel {
    let amount: String
    let price: String?
}

struct SwapTokenSelectTokenViewModel {
    let chainAssetId: ChainAssetId
    let symbol: String
    let networkName: String
    let tokenIcon: ImageViewModelProtocol?
    let networkIcon: ImageViewModelProtocol?
    let balance: SwapTokenSelectBalanceViewModel?
    let addAccountTitle: String?
    let isCurrent: Bool
    let isPending: Bool
    let isDimmed: Bool
}

enum SwapTokenSelectRowViewModel {
    case token(SwapTokenSelectTokenViewModel)
    case retry(IconWithTitleViewModel)
    case loading
}

struct SwapTokenSelectSectionViewModel {
    let title: String
    let subtitle: String?
    let rows: [SwapTokenSelectRowViewModel]

    init(title: String, subtitle: String? = nil, rows: [SwapTokenSelectRowViewModel]) {
        self.title = title
        self.subtitle = subtitle
        self.rows = rows
    }
}

enum SwapTokenSelectListViewModel {
    case loading
    case empty(String)
    case sections([SwapTokenSelectSectionViewModel])
}

struct SwapTokenSelectChipViewModel {
    enum Kind: Equatable {
        case all
        case network(ChainModel.Id)
        case more
    }

    let kind: Kind
    let title: String
    let icon: ImageViewModelProtocol?
    let isSelected: Bool
}

struct SwapTokenSelectNetworkViewModel {
    let chainId: ChainModel.Id
    let network: NetworkViewModel
    let isSelected: Bool
}
