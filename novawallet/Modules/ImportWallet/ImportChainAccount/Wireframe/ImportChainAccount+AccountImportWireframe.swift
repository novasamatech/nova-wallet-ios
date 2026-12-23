import Foundation
import NovaCrypto

extension ImportChainAccount {
    final class AccountImportWireframe: BaseAccountImportWireframe, AccountImportWireframeProtocol {
        let completion: (() -> Void)?

        init(completion: (() -> Void)? = nil) {
            self.completion = completion
        }

        func presentScanner(
            from view: AccountImportViewProtocol?,
            importDelegate: SecretScanImportDelegate
        ) {
            let scanView = SecretScanViewFactory.createView(importDelegate: importDelegate)

            view?.controller.navigationController?.pushViewController(
                scanView.controller,
                animated: true
            )
        }

        func proceed(from view: AccountImportViewProtocol?) {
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
