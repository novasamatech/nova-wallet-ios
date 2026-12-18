import Foundation
import UIKit

struct FeeTokenOffer {
    let symbol: String
    let handler: () -> Void

    init?(
        chainAsset: ChainAsset,
        payerAccountId: AccountId?,
        origin: (estimated: AccountId?, current: () -> AccountId?)? = nil,
        selectedWallet: @escaping () -> MetaAccountModel?,
        handler: @escaping () -> Void
    ) {
        guard let payerAccountId else {
            return nil
        }

        let request = chainAsset.chain.accountRequest()

        func matchesPayer() -> Bool {
            if let origin, origin.estimated == nil || origin.current() != origin.estimated {
                return false
            }

            return selectedWallet()?.fetch(for: request)?.accountId == payerAccountId
        }

        guard matchesPayer() else {
            return nil
        }

        symbol = chainAsset.asset.symbol
        self.handler = {
            guard matchesPayer() else {
                return
            }

            handler()
        }
    }
}

final class FeeTokenRouter {
    static let shared = FeeTokenRouter()

    private(set) var assetListObservable = AssetListModelObservable(state: .init(value: .init()))

    private weak var originView: ControllerBackedProtocol?
    private var originLocale = Locale.current

    func attach(assetListObservable: AssetListModelObservable) {
        self.assetListObservable = assetListObservable
    }

    func showGetToken(from view: ControllerBackedProtocol, chainAsset: ChainAsset, locale: Locale) {
        originView = view
        originLocale = locale

        showGetTokenOptions(
            from: view,
            purchaseHandler: self,
            destinationChainAsset: chainAsset,
            locale: locale,
            offersSwap: true,
            pushesSwap: true
        )
    }
}

extension FeeTokenRouter: GetTokenOptionsPresentable {}

extension FeeTokenRouter: RampFlowManaging, RampDelegate {
    func rampDidComplete(action: RampActionType, chainAsset _: ChainAsset) {
        guard let originView else {
            return
        }

        let locale = originLocale

        popToOrigin(originView.controller) { [weak self, weak originView] in
            self?.presentRampDidComplete(view: originView, action: action, locale: locale)
        }
    }
}

private extension FeeTokenRouter {
    func popToOrigin(_ controller: UIViewController, completion: @escaping () -> Void) {
        if let presentedViewController = controller.presentedViewController {
            presentedViewController.dismiss(animated: true, completion: completion)
        } else {
            CATransaction.begin()
            CATransaction.setCompletionBlock(completion)

            controller.navigationController?.popToViewController(controller, animated: true)

            CATransaction.commit()
        }
    }
}
