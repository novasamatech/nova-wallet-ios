import Foundation
import NovaAnalytics

protocol AnalyticsFunnelFamily {
    associatedtype Subject
    associatedtype Stage

    static func initiated(_ subject: Subject) -> AnalyticsEvent?
    static func confirmed(_ subject: Subject) -> AnalyticsEvent?
    static func completed(_ subject: Subject) -> AnalyticsEvent?
    static func failed(_ subject: Subject, error: Error) -> AnalyticsEvent?
    static func abandoned(_ subject: Subject, stage: Stage) -> AnalyticsEvent?
}

extension AnalyticsFunnelFamily {
    static func initiated(_: Subject) -> AnalyticsEvent? {
        nil
    }

    static func confirmed(_: Subject) -> AnalyticsEvent? {
        nil
    }

    static func completed(_: Subject) -> AnalyticsEvent? {
        nil
    }

    static func failed(_: Subject, error _: Error) -> AnalyticsEvent? {
        nil
    }

    static func abandoned(_: Subject, stage _: Stage) -> AnalyticsEvent? {
        nil
    }
}
