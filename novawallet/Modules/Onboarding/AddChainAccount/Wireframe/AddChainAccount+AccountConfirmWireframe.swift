import Foundation

extension AddChainAccount {
    final class AccountConfirmWireframe: AccountConfirmWireframeProtocol {
        let completion: (() -> Void)?

        init(completion: (() -> Void)? = nil) {
            self.completion = completion
        }

        func proceed(from view: AccountConfirmViewProtocol?) {
            if let completion {
                completion()
                return
            }

            guard let navigationController = view?.controller.navigationController else {
                return
            }

            MainTransitionHelper.transitToMainTabBarController(
                closing: navigationController,
                animated: true
            )
        }
    }
}
