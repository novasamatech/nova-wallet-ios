import XCTest
@testable import NovaAnalytics

final class AnalyticsSessionTrackerTests: XCTestCase {
    private func makeTracker(
        recorder: AnalyticsTrackingSpy,
        now: @escaping () -> Date = { Date() }
    ) -> AnalyticsSessionTracker {
        AnalyticsSessionTracker(
            tracker: recorder,
            applicationHandler: ApplicationHandlerStub(),
            backgroundTaskRunner: ImmediateBackgroundTaskRunner(),
            timeProvider: now
        )
    }

    func testStartSessionTracksEvent() {
        let recorder = AnalyticsTrackingSpy()
        let tracker = makeTracker(recorder: recorder)

        tracker.startSession()

        XCTAssertEqual(recorder.eventNames, ["session_started"])
    }

    func testSceneLaunchKeepsOriginalSessionUntilBackgroundThenRestartsOnce() {
        var now = Date(timeIntervalSince1970: 0)
        let recorder = AnalyticsTrackingSpy()
        let tracker = makeTracker(recorder: recorder, now: { now })
        let notification = Notification(name: .init("foreground"))

        tracker.setup()
        tracker.startSession()
        now = now.addingTimeInterval(35)
        tracker.didReceiveWillEnterForeground(notification: notification)
        now = now.addingTimeInterval(7)
        tracker.didReceiveDidEnterBackground(notification: .init(name: .init("background")))
        tracker.didReceiveWillEnterForeground(notification: notification)
        tracker.didReceiveWillEnterForeground(notification: notification)

        XCTAssertEqual(recorder.eventNames, ["session_started", "session_ended", "session_started"])
        let ended = recorder.events.first { $0.name == .sessionEnded }
        XCTAssertEqual(ended?.properties[.durationBucket], .enumerated(DurationBucket.from30sTo60s.rawValue))
    }

    func testExplicitStartAfterConsentResetsTheSession() {
        var now = Date(timeIntervalSince1970: 0)
        let recorder = AnalyticsTrackingSpy()
        let tracker = makeTracker(recorder: recorder, now: { now })

        tracker.startSession()
        now = now.addingTimeInterval(35)
        tracker.startSession()
        tracker.didReceiveWillEnterForeground(notification: .init(name: .init("foreground")))
        now = now.addingTimeInterval(7)
        tracker.didReceiveDidEnterBackground(notification: .init(name: .init("background")))

        XCTAssertEqual(recorder.eventNames, ["session_started", "session_started", "session_ended"])
        XCTAssertEqual(recorder.events.last?.properties[.durationBucket], .enumerated(DurationBucket.from5sTo15s.rawValue))
    }

    func testThrottleClearsPreviousForegroundPeriod() {
        let recorder = AnalyticsTrackingSpy()
        let tracker = makeTracker(recorder: recorder)

        tracker.setup()
        tracker.startSession()
        tracker.throttle()
        tracker.setup()
        tracker.didReceiveWillEnterForeground(notification: .init(name: .init("foreground")))

        XCTAssertEqual(recorder.eventNames, ["session_started", "session_started"])
    }

    func testBackgroundTracksDurationAndFlushes() {
        var now = Date(timeIntervalSince1970: 0)
        let recorder = AnalyticsTrackingSpy()
        let tracker = makeTracker(recorder: recorder, now: { now })

        tracker.startSession()
        now = now.addingTimeInterval(42)
        tracker.didReceiveDidEnterBackground(notification: .init(name: .init("test")))

        XCTAssertEqual(recorder.eventNames, ["session_started", "session_ended"])
        XCTAssertEqual(recorder.flushReasons, [.background])
        XCTAssertEqual(
            recorder.events.last?.properties[.durationBucket],
            .enumerated(DurationBucket.from30sTo60s.rawValue)
        )
    }
}
