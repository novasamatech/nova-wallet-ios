import Foundation
import Foundation_iOS

enum WalletHistoryFilterRow: Int, CaseIterable {
    case transfers
    case swaps
    case rewardsAndSlashes
    case extrinsics

    var title: LocalizableResource<String> {
        switch self {
        case .transfers:
            return LocalizableResource { locale in
                R.string(preferredLanguages: locale.rLanguages).localizable.walletFiltersTransfers()
            }
        case .rewardsAndSlashes:
            return LocalizableResource { locale in
                R.string(preferredLanguages: locale.rLanguages).localizable.walletFiltersRewardsAndSlashes()
            }
        case .extrinsics:
            return LocalizableResource { locale in
                R.string(preferredLanguages: locale.rLanguages).localizable.walletFiltersExtrinsics()
            }
        case .swaps:
            return LocalizableResource { locale in
                R.string(preferredLanguages: locale.rLanguages).localizable.commonSwapTitle()
            }
        }
    }

    var filter: WalletHistoryFilter {
        switch self {
        case .transfers:
            return .transfers
        case .rewardsAndSlashes:
            return .rewardsAndSlashes
        case .extrinsics:
            return .extrinsics
        case .swaps:
            return .swaps
        }
    }
}

struct WalletHistoryFilterItemViewModel {
    let title: LocalizableResource<String>
    let isOn: Bool
}

struct WalletHistoryFilterViewModel {
    struct Section {
        let title: LocalizableResource<String>
        let items: [WalletHistoryFilterItemViewModel]
    }

    let sections: [Section]
    let canApply: Bool
    let canReset: Bool
}
