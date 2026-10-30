import Cuckoo
@testable import novawallet
import NovaAnalytics
import XCTest

final class FunnelTrackerTests: XCTestCase {
    private let tracker = MockAnalyticsTrackingProtocol().withEnabledDefaultImplementation(AnalyticsTrackingProtocolStub())
    private let subject = StakeFunnelSubject(type: .direct, network: .networkName("Polkadot"), amount: 10, price: nil)
    private let network = AnalyticsContentValue.networkName("Polkadot")!
    private let abandoned = AnalyticsEvent.stakingAbandoned(stage: .confirm)

    func testSendsAbandonedWhenReleasedBeforeTheProceedPoint() {
        release(afterRecording: .confirmed)
        assertTracked([.stakingConfirmed(type: .direct, network: network, amount: 10, rate: nil), abandoned])
    }

    func testDoesNotAbandonAfterTheProceedPoint() {
        release(afterRecording: .completed)
        assertTracked([.stakingCompleted(type: .direct, network: network, amount: 10, rate: nil)])
    }

    func testMapsFailureToTheTransactionFailureReason() {
        let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        release(afterRecording: .failed(error))
        let reason = error.analyticsTransactionFailureReason
        assertTracked([.stakingFailed(type: .direct, network: network, reason: reason), abandoned])
    }
}

private extension FunnelTrackerTests {
    func release(afterRecording step: FunnelStep) {
        FunnelTracker<StakeFunnel>(subject: subject, stage: .confirm, proceedsOn: .completed, tracker: tracker).record(step)
    }

    func assertTracked(_ expected: [AnalyticsEvent]) {
        let events = ArgumentCaptor<AnalyticsEvent>()
        verify(tracker, times(expected.count)).track(events.capture())
        XCTAssertEqual(events.allValues, expected)
    }
}
