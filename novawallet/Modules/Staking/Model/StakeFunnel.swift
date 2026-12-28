import Foundation
import NovaAnalytics

struct StakeFunnelSubject {
    let type: StakingAnalyticsType
    let network: AnalyticsContentValue?
    let amount: Decimal
    var price: PriceData?
}

enum StakeFunnel: AnalyticsFunnelFamily {
    typealias Subject = StakeFunnelSubject
    typealias Stage = StakingStage

    static func confirmed(_ subject: StakeFunnelSubject) -> AnalyticsEvent? {
        subject.network.map { network in
            AnalyticsEvent.stakingConfirmed(
                type: subject.type,
                network: network,
                amount: subject.amount,
                rate: subject.price?.analyticsRate
            )
        }
    }

    static func completed(_ subject: StakeFunnelSubject) -> AnalyticsEvent? {
        subject.network.map { network in
            AnalyticsEvent.stakingCompleted(
                type: subject.type,
                network: network,
                amount: subject.amount,
                rate: subject.price?.analyticsRate
            )
        }
    }

    static func failed(_ subject: StakeFunnelSubject, error: Error) -> AnalyticsEvent? {
        subject.network.map { network in
            AnalyticsEvent.stakingFailed(
                type: subject.type,
                network: network,
                reason: error.analyticsTransactionFailureReason
            )
        }
    }

    static func abandoned(_: StakeFunnelSubject, stage: StakingStage) -> AnalyticsEvent? {
        .stakingAbandoned(stage: stage)
    }
}
