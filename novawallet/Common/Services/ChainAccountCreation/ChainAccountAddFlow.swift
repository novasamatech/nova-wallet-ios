import UIKit
import Foundation_iOS

final class ChainAccountAddFlow: ActionsManagePresentable, CloudBackupRemindPresentable, AlertPresentable,
    ErrorPresentable {
    enum Presentation {
        case push
        case modal
    }

    let wallet: MetaAccountModel
    let chain: ChainModel
    let presentation: Presentation
    let onAccountAdded: () -> Void

    private let creationService: ChainAccountCreationServiceProtocol
    private let cloudBackupSyncService = CloudBackupSyncMediatorFacade.sharedMediator.syncService
    private weak var view: ControllerBackedProtocol?
    private weak var modalNavigation: UIViewController?

    init(
        wallet: MetaAccountModel,
        chain: ChainModel,
        creationService: ChainAccountCreationServiceProtocol,
        presentation: Presentation,
        onAccountAdded: @escaping () -> Void
    ) {
        self.wallet = wallet
        self.chain = chain
        self.creationService = creationService
        self.presentation = presentation
        self.onAccountAdded = onAccountAdded
    }

    func start(
        from view: ControllerBackedProtocol,
        title: LocalizableResource<String>,
        createTitle: LocalizableResource<String>,
        importTitle: LocalizableResource<String>
    ) {
        self.view = view

        let actions = [(R.image.iconCircleOutline(), createTitle), (R.image.iconImportWallet(), importTitle)]
            .map { icon, title in
                LocalizableResource { ActionManageViewModel(icon: icon, title: title.value(for: $0)) }
            }

        let context = ModalPickerClosureContext { index in
            self.didSelect(Option(rawValue: index))
        }

        presentActionsManage(from: view, actions: actions, title: title, delegate: self, context: context)
    }
}

private extension ChainAccountAddFlow {
    enum Option: Int {
        case create
        case importExisting
    }

    var screensCompletion: (() -> Void)? {
        switch presentation {
        case .push:
            nil
        case .modal:
            {
                guard let navigation = self.modalNavigation, navigation.presentingViewController != nil else {
                    self.onAccountAdded()
                    return
                }

                navigation.dismiss(animated: true, completion: self.onAccountAdded)
            }
        }
    }

    func didSelect(_ option: Option?) {
        let canAutoSync = cloudBackupSyncService.getState().canAutoSync

        switch option {
        case .create where canAutoSync:
            showCloudBackupRemind(from: view) { self.createSilently() }
        case .create:
            showCreate()
        case .importExisting where canAutoSync:
            showCloudBackupRemind(from: view) { self.showImportOptions() }
        case .importExisting:
            showImportOptions()
        case .none:
            break
        }
    }

    func createSilently() {
        creationService.createAccount(for: wallet.metaId, chain: chain) { result in
            switch result {
            case .success:
                self.onAccountAdded()
            case let .failure(error):
                let locale = LocalizationManager.shared.selectedLocale

                if !self.present(error: error, from: self.view, locale: locale) {
                    Logger.shared.error("Account creation error: \(error)")
                }
            }
        }
    }

    func showCreate() {
        guard let createView = AccountCreateViewFactory.createViewForReplaceChainAccount(
            metaAccountModel: wallet,
            chainModelId: chain.chainId,
            isEthereumBased: chain.isEthereumBased,
            completion: screensCompletion
        ) else {
            return
        }

        show(createView.controller)
    }

    func showImportOptions() {
        let options = SecretSource.chainAccountImportOptions

        let context = ModalPickerClosureContext { index in
            self.showImport(secretSource: options[index])
        }

        guard let picker = ModalPickerFactory.createPickerListForSecretSource(
            options: options,
            delegate: self,
            context: context
        ) else {
            return
        }

        view?.controller.present(picker, animated: true)
    }

    func showImport(secretSource: SecretSource) {
        guard let importView = AccountImportViewFactory.createViewForReplaceChainAccount(
            secretSource: secretSource,
            modelId: chain.chainId,
            isEthereumBased: chain.isEthereumBased,
            in: wallet,
            completion: screensCompletion
        ) else {
            return
        }

        show(importView.controller)
    }

    func show(_ controller: UIViewController) {
        switch presentation {
        case .push:
            controller.hidesBottomBarWhenPushed = true
            view?.controller.navigationController?.pushViewController(controller, animated: true)
        case .modal:
            let navigationController = NovaNavigationController(rootViewController: controller)
            navigationController.modalPresentationStyle = .fullScreen
            modalNavigation = navigationController

            controller.navigationItem.leftBarButtonItem = UIBarButtonItem(
                image: R.image.iconBack(),
                primaryAction: UIAction { [weak navigationController] _ in
                    navigationController?.presentingViewController?.dismiss(animated: true)
                }
            )

            view?.controller.present(navigationController, animated: true)
        }
    }
}

extension ChainAccountAddFlow: ModalPickerViewControllerDelegate {
    func modalPickerDidSelectModelAtIndex(_ index: Int, context: AnyObject?) {
        (context as? ModalPickerClosureContext)?.process(selectedIndex: index)
    }
}
