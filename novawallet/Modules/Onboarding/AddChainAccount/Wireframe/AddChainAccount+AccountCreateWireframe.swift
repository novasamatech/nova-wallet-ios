import Foundation
import NovaCrypto

extension AddChainAccount {
    final class AccountCreateWireframe: AccountCreateWireframeProtocol {
        let completion: (() -> Void)?

        init(completion: (() -> Void)? = nil) {
            self.completion = completion
        }

        func confirm(
            from view: AccountCreateViewProtocol?,
            request: ChainAccountImportMnemonicRequest,
            metaAccountModel: MetaAccountModel,
            chainModelId: ChainModel.Id
        ) {
            guard let confirmationController = AccountConfirmViewFactory.createViewForReplace(
                request: request,
                metaAccountModel: metaAccountModel,
                chainModelId: chainModelId,
                completion: completion
            )?.controller
            else {
                return
            }

            if let navigationController = view?.controller.navigationController {
                navigationController.pushViewController(confirmationController, animated: true)
            }
        }

        func cancelFlow(from view: AccountCreateViewProtocol?) {
            guard completion != nil else {
                view?.controller.navigationController?.popViewController(animated: true)
                return
            }

            view?.controller.navigationController?.presentingViewController?.dismiss(animated: true)
        }
    }
}
