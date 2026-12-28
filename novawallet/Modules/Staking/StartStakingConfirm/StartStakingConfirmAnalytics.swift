import Foundation
import NovaModuleSeam

final class StartStakingConfirmAnalytics {
    private let funnel: FunnelTracker<StakeFunnel>

    init(stakingOption: SelectedStakingOption, chainAsset: ChainAsset, amount: Decimal) {
        funnel = FunnelTracker(
            subject: StakeFunnelSubject(
                type: stakingOption.analyticsType,
                network: chainAsset.chain.analyticsNetworkName,
                amount: amount,
                price: nil
            ),
            stage: .confirm,
            proceedsOn: .completed
        )
    }
}

extension StartStakingConfirmAnalytics: StartStakingConfirmInteractorInputProtocolObserver {
    func observe(_ call: StartStakingConfirmInteractorInputProtocolCall, phase: ModuleSeamPhase) {
        guard phase == .will, case .submit = call else {
            return
        }

        funnel.record(.confirmed)
    }
}

extension StartStakingConfirmAnalytics: StartStakingConfirmInteractorOutputProtocolObserver {
    func observe(_ call: StartStakingConfirmInteractorOutputProtocolCall, phase: ModuleSeamPhase) {
        guard phase == .will else {
            return
        }

        switch call {
        case let .didReceivePrice(price):
            funnel.subject.price = price
        case .didReceiveConfirmation:
            funnel.record(.completed)
        case let .didReceiveError(.confirmation(error)):
            funnel.record(.failed(error))
        case .didReceiveAssetBalance, .didReceiveFee, .didReceiveRestrictions, .didReceiveError:
            break
        }
    }
}
