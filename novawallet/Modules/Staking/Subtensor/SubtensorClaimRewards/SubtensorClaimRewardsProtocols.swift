import Foundation
import NovaModuleSeam

protocol SubtensorClaimRewardsViewProtocol: StakingGenericRewardsViewProtocol {
    func didReceiveValidator(viewModel: DisplayAddressViewModel)
    func didReceive(viewModel: SubtensorClaimRewardsViewModel)
}

@ModuleSeam
protocol SubtensorClaimRewardsPresenterProtocol: StakingGenericRewardsPresenterProtocol {
    func selectValidator()
}

protocol SubtensorClaimRewardsInteractorInputProtocol: SubtensorBaseInteractorInputProtocol {
    func refreshPendingClaims(for claimable: [SubtensorRootClaimPreview]?)
}

@ModuleSeam
protocol SubtensorClaimRewardsInteractorOutputProtocol: SubtensorBaseInteractorOutputProtocol {
    func didReceive(pendingClaimHotkeys: Set<AccountId>)
}

extension SubtensorClaimRewardsPresenterProtocolSeam: SubtensorClaimRewardsPresenterProtocolForwarding {}
extension SubtensorClaimRewardsInteractorOutputProtocolSeam: SubtensorClaimRewardsInteractorOutputProtocolForwarding {}
