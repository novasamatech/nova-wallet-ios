import Foundation
import NovaAnalytics

struct SubtensorStakeFunnelSubject {
    var staking: SubtensorAnalyticsSubject?
    var mode: StakingMode?
    var amount: AmountBucket?
    var validatorSource: StakingValidatorSource?
    var slippage: SlippageBucket?
    var priceMoved = false
    var abandonTarget: StakingAnalyticsTarget?
    var tracksAbandon = false
}

enum SubtensorStakeFunnel: AnalyticsFunnelFamily {
    typealias Subject = SubtensorStakeFunnelSubject
    typealias Stage = StakingStage

    static func initiated(_ subject: SubtensorStakeFunnelSubject) -> AnalyticsEvent? {
        guard
            let staking = subject.staking,
            let mode = subject.mode,
            let validatorSource = subject.validatorSource else {
            return nil
        }

        return .subtensorStakingInitiated(
            subject: staking,
            mode: mode,
            validatorSource: validatorSource,
            slippage: subject.slippage,
            amount: subject.amount
        )
    }

    static func confirmed(_ subject: SubtensorStakeFunnelSubject) -> AnalyticsEvent? {
        guard let staking = subject.staking, let mode = subject.mode else {
            return nil
        }

        return .subtensorStakingConfirmed(
            subject: staking,
            mode: mode,
            priceMoved: subject.priceMoved,
            amount: subject.amount
        )
    }

    static func abandoned(_ subject: SubtensorStakeFunnelSubject, stage: StakingStage) -> AnalyticsEvent? {
        subject.tracksAbandon ? .subtensorStakingAbandoned(stage: stage, target: subject.abandonTarget) : nil
    }
}
