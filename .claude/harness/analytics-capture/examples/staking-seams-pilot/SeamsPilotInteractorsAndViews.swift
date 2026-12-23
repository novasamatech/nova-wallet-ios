// Analytics capture kit, worked example: the staking seams pilot. Applied by bin/apply.sh --examples.

import BigInt
@testable import novawallet

final class HarnessStartStakingInteractor: StartStakingConfirmInteractorInputProtocol {
    weak var presenter: AnyObject?
    private(set) var calls: [String] = []

    func setup() { calls.append("setup") }
    func remakeSubscriptions() { calls.append("remakeSubscriptions") }
    func retryRestrinctions() { calls.append("retryRestrinctions") }
    func estimateFee() { calls.append("estimateFee") }
    func submit() { calls.append("submit") }
}

final class HarnessSubtensorInteractor: SubtensorStakeSetupInteractorInputProtocol,
    SubtensorUnstakeSetupInteractorInputProtocol, SubtensorClaimRewardsInteractorInputProtocol {
    typealias ValidatingQuoteCompletion = (Result<SubtensorTradeQuote, Error>) -> Void

    weak var presenter: AnyObject?
    private(set) var calls: [String] = []
    private(set) var lastShieldQuoteOperation: SubtensorOperation?
    private var validatingQuoteCompletions: [ValidatingQuoteCompletion] = []

    var pendingValidatingQuotes: Int {
        validatingQuoteCompletions.count
    }

    func completeValidatingQuote(with result: Result<SubtensorTradeQuote, Error>) {
        let completion = validatingQuoteCompletions.removeLast()
        completion(result)
    }

    func setup() { calls.append("setup") }
    func estimateFee(for _: SubtensorOperation) { calls.append("estimateFee") }

    func estimateShieldQuote(for operation: SubtensorOperation) {
        lastShieldQuoteOperation = operation
        calls.append("estimateShieldQuote")
    }

    func cancelShieldQuote() { calls.append("cancelShieldQuote") }
    func refreshPreflight(for _: AccountId, netuid _: UInt16) { calls.append("refreshPreflight") }
    func refreshQuote(for _: SubtensorTradeQuoteRequest) { calls.append("refreshQuote") }

    func requestValidatingQuote(
        for _: SubtensorTradeQuoteRequest,
        completion: @escaping (Result<SubtensorTradeQuote, Error>) -> Void
    ) {
        calls.append("requestValidatingQuote")
        validatingQuoteCompletions.append(completion)
    }

    func refreshPositions() { calls.append("refreshPositions") }
    func loadExistentialDeposit() { calls.append("loadExistentialDeposit") }
    func loadCatalogue() { calls.append("loadCatalogue") }
    func loadSubnetLogos() { calls.append("loadSubnetLogos") }
    func loadNovaFeeRate() { calls.append("loadNovaFeeRate") }
    func loadCostBasis(for _: UInt16) { calls.append("loadCostBasis") }
    func loadRootHolds(for _: [AccountId]) { calls.append("loadRootHolds") }
    func retryRootHolds() { calls.append("retryRootHolds") }

    func loadQuickPickSnapshot(for _: SubtensorQuickPickOrder, selectedRef _: SubtensorSubnetRef?) {
        calls.append("loadQuickPickSnapshot")
    }

    func observeTaoFunding() { calls.append("observeTaoFunding") }
    func cancelQuickPickSnapshot() { calls.append("cancelQuickPickSnapshot") }
    func loadBlockTime() { calls.append("loadBlockTime") }

    func presetValidator(on _: SubtensorSubnetRef, existingHotkey _: AccountId?) {
        calls.append("presetValidator")
    }

    func loadLockedValidator(_: AccountId, on _: SubtensorSubnetRef) { calls.append("loadLockedValidator") }
    func loadHeldValidators(_: [AccountId], on _: SubtensorSubnetRef) { calls.append("loadHeldValidators") }
    func loadSubnet(netuid _: UInt16) { calls.append("loadSubnet") }
    func loadYields(netuid _: UInt16) { calls.append("loadYields") }
    func loadRankingView() { calls.append("loadRankingView") }
    func saveSlippage(_: BigRational) { calls.append("saveSlippage") }

    func loadSubnetsInfo(for _: UInt16) { calls.append("loadSubnetsInfo") }
    func loadValidator(_: AccountId, on _: SubtensorSubnetRef) { calls.append("loadValidator") }
    func loadValidators(_: [AccountId], on _: SubtensorSubnetRef) { calls.append("loadValidators") }
    func loadGroupHotkeys(_: [AccountId], netuid _: UInt16) { calls.append("loadGroupHotkeys") }

    func refreshPendingClaims(for _: [SubtensorRootClaimPreview]?) { calls.append("refreshPendingClaims") }
}

final class HarnessStartStakingView: CaptureViewDouble, StartStakingConfirmViewProtocol {
    func didReceiveAmount(viewModel _: BalanceViewModelProtocol) {}
    func didReceiveWallet(viewModel _: StackCellViewModel) {}
    func didReceiveAccount(viewModel _: DisplayAddressViewModel) {}
    func didReceiveFee(viewModel _: BalanceViewModelProtocol?) {}
    func didReceiveStakingType(viewModel _: String) {}
    func didReceiveStakingDetails(title _: String, info _: DisplayAddressViewModel) {}
}

final class HarnessConfirmView: CaptureViewDouble, SubtensorConfirmViewProtocol {
    private(set) var lastViewModel: SubtensorConfirmViewModel?

    func didReceiveWallet(viewModel _: DisplayWalletViewModel) {}
    func didReceiveAccount(viewModel _: DisplayAddressViewModel) {}
    func didReceiveValidator(viewModel _: DisplayAddressViewModel) {}
    func didReceiveTileIcons(viewModel _: SubtensorConfirmTileIconsViewModel) {}

    func didReceive(viewModel: SubtensorConfirmViewModel) {
        lastViewModel = viewModel
    }

    func didReceiveShield(viewModel _: SubtensorConfirmShieldViewModel?) {}
}

final class HarnessStakeSetupView: CaptureViewDouble, SubtensorStakeSetupViewProtocol {
    func didReceiveAmount(inputViewModel _: AmountInputViewModelProtocol) {}
    func didReceiveAmountAsset(viewModel _: AssetBalanceViewModelProtocol) {}
    func didReceive(viewModel _: SubtensorStakeSetupViewModel) {}
}

final class HarnessUnstakeSetupView: CaptureViewDouble, SubtensorUnstakeSetupViewProtocol {
    func didReceiveAmount(inputViewModel _: AmountInputViewModelProtocol) {}
    func didReceiveAmountAsset(viewModel _: AssetViewModel) {}
    func didReceive(viewModel _: SubtensorUnstakeSetupViewModel) {}
}

final class HarnessClaimRewardsView: CaptureViewDouble, SubtensorClaimRewardsViewProtocol {
    func didReceiveAmount(viewModel _: BalanceViewModelProtocol) {}
    func didReceiveWallet(viewModel _: DisplayWalletViewModel) {}
    func didReceiveAccount(viewModel _: DisplayAddressViewModel) {}
    func didReceiveFee(viewModel _: BalanceViewModelProtocol?) {}
    func didReceiveValidator(viewModel _: DisplayAddressViewModel) {}
    func didReceive(viewModel _: SubtensorClaimRewardsViewModel) {}
}
