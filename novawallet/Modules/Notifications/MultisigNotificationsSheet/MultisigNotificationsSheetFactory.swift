import UIKit
import Foundation
import Foundation_iOS
import UIKit_iOS

enum MultisigNotificationsSheetFactory {
    static func createMultisigNotificationsPromo(
        transitionCompletion: @escaping MessageSheetCallback,
        enableSettingsClosure: @escaping MessageSheetCallback
    ) -> MessageSheetViewProtocol? {
        let title = LocalizableResource { locale in
            R.string(preferredLanguages: locale.rLanguages).localizable.multisigNotificationsPromoSheetTitle()
        }
        let message = LocalizableResource { locale in
            R.string(preferredLanguages: locale.rLanguages).localizable.multisigNotificationsPromoSheetMessage()
        }

        let enableSettingsAction = MessageSheetAction(
            title: LocalizableResource { locale in
                R.string(preferredLanguages: locale.rLanguages).localizable.commonEnableSettings()
            },
            handler: enableSettingsClosure
        )

        let viewModel = MessageSheetViewModel<UIImage, MessageSheetNoContentViewModel>(
            title: title,
            message: message,
            graphics: R.image.iconNotificationRing(),
            content: nil,
            mainAction: enableSettingsAction,
            secondaryAction: .notNowAction(for: {})
        )

        let presenter = MessageSheetPresenter(wireframe: MessageSheetWireframe())
        let view = MultisigNotificationsSheetViewController(
            presenter: presenter,
            viewModel: viewModel,
            localizationManager: LocalizationManager.shared
        )
        presenter.view = view
        view.transitionCompletion = transitionCompletion
        view.preferredContentSize = CGSize(width: 0.0, height: 312.0)

        let factory = ModalSheetPresentationFactory(configuration: ModalSheetPresentationConfiguration.novaManual)
        view.modalTransitioningFactory = factory
        view.modalPresentationStyle = .custom

        return view
    }
}

private final class MultisigNotificationsSheetViewController: MessageSheetViewController<
    MessageSheetImageView,
    MessageSheetNoContentView
> {
    var transitionCompletion: MessageSheetCallback?

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        // Also runs when an interactive dismissal is cancelled.
        if let transitionCompletion {
            DispatchQueue.main.async(execute: transitionCompletion)
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)

        if let transitionCompletion {
            DispatchQueue.main.async(execute: transitionCompletion)
        }
    }
}
