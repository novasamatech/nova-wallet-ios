import Foundation
import Foundation_iOS

extension SwapTokenSelectPresenter {
    func hasAccount(on chain: ChainModel) -> Bool {
        wallet.fetch(for: chain.accountRequest()) != nil
    }

    func startAddingAccount(for chainAsset: ChainAsset) {
        guard let view else {
            return
        }

        switch wallet.type {
        case .secrets:
            let networkName = chainAsset.chain.name

            let flow = ChainAccountAddFlow(
                wallet: wallet,
                chain: chainAsset.chain,
                creationService: chainAccountCreationService,
                presentation: .modal
            ) { [weak self] in
                self?.didAddAccount(for: chainAsset)
            }

            flow.start(
                from: view,
                title: LocalizableResource { locale in
                    R.string(preferredLanguages: locale.rLanguages).localizable.accountNotFoundActionsTitle(networkName)
                },
                createTitle: LocalizableResource { locale in
                    R.string(preferredLanguages: locale.rLanguages).localizable.onboardingCreateChainAccount()
                },
                importTitle: LocalizableResource { locale in
                    R.string(preferredLanguages: locale.rLanguages).localizable.walletImportExisting()
                }
            )
        case .proxied, .multisig:
            wireframe.presentNoAccountSupport(
                from: view,
                walletType: wallet.type,
                chainName: chainAsset.chain.name,
                locale: selectedLocale
            )
        case .watchOnly, .ledger, .genericLedger, .polkadotVault, .paritySigner:
            guard let viewModel = SwapNoAccountSheetViewModelFactory.createViewModel(
                walletType: wallet.type,
                chainAsset: chainAsset,
                side: side
            ) else {
                return
            }

            wireframe.showAddAccountUnavailable(from: view, viewModel: viewModel)
        }
    }
}
