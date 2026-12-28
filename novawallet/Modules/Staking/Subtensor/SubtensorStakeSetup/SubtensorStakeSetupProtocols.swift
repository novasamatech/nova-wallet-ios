import Foundation
import NovaModuleSeam

@ModuleSeam
protocol SubtensorStakeSetupViewProtocol: ControllerBackedProtocol, LoadableViewProtocol {
    func didReceiveAmount(inputViewModel: AmountInputViewModelProtocol)
    func didReceiveAmountAsset(viewModel: AssetBalanceViewModelProtocol)
    func didReceive(viewModel: SubtensorStakeSetupViewModel)
}

@ModuleSeam
protocol SubtensorStakeSetupPresenterProtocol: AnyObject {
    func showAllSubnets()
    func retry()
    func setup()
    func didAppear()
    func updateAmount(_ newValue: Decimal?)
    func selectMax()
    func selectAmountPercentage(_ percentage: Float)
    func selectValidator()
    func selectCardHeader()
    func selectSettings()
    func showSwapRateInfo()
    func showAvgBuyPriceInfo()
    func getTao()
    func proceed()
}

enum SubtensorTaoFunding {
    case swap(SwapTokensFlowStateProtocol)
    case receive
}

protocol SubtensorStakeSetupInteractorInputProtocol: SubtensorBaseInteractorInputProtocol {
    func loadQuickPickSnapshot(for order: SubtensorQuickPickOrder, selectedRef: SubtensorSubnetRef?)
    func cancelQuickPickSnapshot()
    func observeTaoFunding()
    func loadBlockTime()
    func presetValidator(on subnet: SubtensorSubnetRef, existingHotkey: AccountId?)
    func loadLockedValidator(_ hotkey: AccountId, on subnet: SubtensorSubnetRef)
    func loadHeldValidators(_ hotkeys: [AccountId], on subnet: SubtensorSubnetRef)
    func loadSubnet(netuid: UInt16)
    func loadYields(netuid: UInt16)
    func loadRankingView()
    func saveSlippage(_ tolerance: BigRational)
}

@ModuleSeam
protocol SubtensorStakeSetupInteractorOutputProtocol: SubtensorBaseInteractorOutputProtocol {
    func didReceiveQuickPickSnapshot(_ result: Result<SubtensorQuickPickSnapshot, Error>)
    func didReceiveValidator(_ validator: SubtensorValidatorDirectoryItem?, on subnet: SubtensorSubnetRef)
    func didReceiveHeldValidators(_ validators: [AccountId: SubtensorValidatorDirectoryItem], hotkeys: [AccountId])
    func didFailHeldValidators(for hotkeys: [AccountId])
    func didFailValidator(_ error: Error, on subnet: SubtensorSubnetRef)
    func didReceiveSubnet(_ target: SubtensorStakeTarget)
    func didFailSubnet(_ error: Error)
    func didReceiveYields(_ yields: SubtensorAlphaYields?, netuid: UInt16)
    func didReceiveRankingView(_ rankingView: SubtensorRankedSubnets?)
    func didReceiveTaoFunding(_ funding: SubtensorTaoFunding?)
    func didReceiveBlockTime(_ blockTime: BlockTime)
}

@ModuleSeam
protocol SubtensorStakeSetupWireframeProtocol: AlertPresentable, ErrorPresentable, FeeRetryable,
    CommonRetryable, SubtensorErrorPresentable, SubtensorInfoSheetPresentable,
    SubtensorValidatorInfoPresentable, CollatorStakingDelegationSelectable {
    func showAllSubnets(
        from view: SubtensorStakeSetupViewProtocol?,
        browseState: SubtensorSubnetBrowseState,
        delegate: SubtensorSubnetSelectDelegate,
        mode: SubtensorStakeSetupMode,
        rootEntryPresentation: SubtensorRootEntryPresentation
    )

    func showTaoFunding(
        from view: SubtensorStakeSetupViewProtocol?,
        funding: SubtensorTaoFunding,
        account: MetaChainAccountResponse
    )

    func showGetTaoOptions(from view: SubtensorStakeSetupViewProtocol?, locale: Locale)

    func showConfirmation(
        from view: ControllerBackedProtocol?,
        model: SubtensorConfirmModel
    )

    func showValidatorSelection(
        from view: SubtensorStakeSetupViewProtocol?,
        target: SubtensorStakeTarget,
        selectedHotkey: AccountId?,
        recommendedHotkey: AccountId?,
        delegate: SubtensorValidatorSelectDelegate
    )

    func showSubnetDetails(
        from view: SubtensorStakeSetupViewProtocol?,
        input: SubtensorSubnetDetailsInput,
        delegate: SubtensorSubnetSelectDelegate
    )

    func showRootDetails(
        from view: SubtensorStakeSetupViewProtocol?,
        browseState: SubtensorSubnetBrowseState
    )

    func showSlippageSettings(
        from view: SubtensorStakeSetupViewProtocol?,
        current: BigRational,
        completion: @escaping (BigRational) -> Void
    )
}

extension SubtensorStakeSetupViewProtocolSeam: SubtensorStakeSetupViewProtocolForwarding {}
extension SubtensorStakeSetupPresenterProtocolSeam: SubtensorStakeSetupPresenterProtocolForwarding {}
extension SubtensorStakeSetupInteractorOutputProtocolSeam: SubtensorStakeSetupInteractorOutputProtocolForwarding {}
extension SubtensorStakeSetupWireframeProtocolSeam: SubtensorStakeSetupWireframeProtocolForwarding {}
