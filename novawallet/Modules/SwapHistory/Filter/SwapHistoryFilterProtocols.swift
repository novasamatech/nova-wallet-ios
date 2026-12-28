import Foundation
import Foundation_iOS

protocol SwapHistoryFilterWireframeProtocol: AnyObject {
    func complete(view: WalletHistoryFilterViewProtocol?, applying filter: SwapHistoryFilter)
}

enum SwapHistoryFilterSection: Int, CaseIterable {
    case show
    case route

    var title: LocalizableResource<String> {
        LocalizableResource { locale in
            let strings = R.string(preferredLanguages: locale.rLanguages).localizable

            switch self {
            case .show:
                return strings.walletFiltersHeader()
            case .route:
                return strings.swapsDetailsRoute()
            }
        }
    }
}

extension SwapHistoryStatusGroup {
    var title: LocalizableResource<String> {
        LocalizableResource { locale in
            let strings = R.string(preferredLanguages: locale.rLanguages).localizable

            switch self {
            case .pending:
                return strings.transactionStatusPending()
            case .completed:
                return strings.transactionStatusCompleted()
            case .failedAndRefunded:
                return strings.swapsHistoryFilterFailedRefunded()
            }
        }
    }
}

extension SwapHistoryRouteGroup {
    var title: LocalizableResource<String> {
        LocalizableResource { locale in
            let strings = R.string(preferredLanguages: locale.rLanguages).localizable

            switch self {
            case .onChain:
                return strings.swapsHistoryFilterOnChain()
            case .changeNow:
                return strings.swapsHistoryFilterChangeNow()
            }
        }
    }
}
