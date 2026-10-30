import Cuckoo
@testable import novawallet
import NovaModuleSeam
import XCTest

final class DataValidationRunnerReportingTests: XCTestCase {
    private let observer = MockDataValidationObserving().withEnabledDefaultImplementation(DataValidationObservingStub())
    private var successes = 0

    func testStopResumeAndReleaseReachTheScopeObserver() {
        weak var kept: DataValidatingDelegate?
        let warning = WarningConditionViolation(onWarning: { kept = $0 }, preservesCondition: { false })
        let runner = run(scopedRunner(warning.identified(as: .feeReserve))) { _ in kept?.didCompleteWarningHandling() }
        assertReports([.stopped(.feeReserve, .warning), .resumed, .released], from: runner)
        XCTAssertEqual(successes, 1)
    }

    func testAsyncResumeReachesTheScopeObserver() {
        let quote = AsyncWarningConditionViolation(onWarning: { _ in }, preservesCondition: { _ in })
        let runner = run(scopedRunner(quote.identified(as: .realtimeQuote))) { $0.didCompleteAsyncHandling() }
        assertReports([.stopped(.realtimeQuote, .asyncProcess), .resumed, .released], from: runner)
    }

    func testRunnerCreatedOutsideAScopeReportsNothing() {
        let warning = WarningConditionViolation(onWarning: { _ in }, preservesCondition: { false })
        run(DataValidationRunner(validators: [warning.identified(as: .feeReserve)])) { $0.didCompleteWarningHandling() }
        verifyNoMoreInteractions(observer)
        XCTAssertEqual(successes, 1)
    }

    func testScopeWithoutAnObservingCompanionLeavesValidationUnchanged() {
        let companion = NSObject()
        var errors = 0
        let failing = ErrorConditionViolation(onError: { errors += 1 }, preservesCondition: { false })
        run(scopedRunner(failing.identified(as: .balance), observer: companion)) { _ in }
        XCTAssertEqual(errors, 1)
        XCTAssertEqual(successes, 0)
    }
}

private extension DataValidationRunnerReportingTests {
    func scopedRunner(_ validator: DataValidating, observer scopeObserver: AnyObject? = nil) -> DataValidationRunner {
        ModuleSeamScope.$current.withValue(ModuleSeamScope(observer: scopeObserver ?? observer)) {
            DataValidationRunner(validators: [validator])
        }
    }

    @discardableResult
    func run(_ runner: DataValidationRunner, resume: (DataValidationRunner) -> Void) -> ObjectIdentifier {
        runner.runValidation { self.successes += 1 }
        resume(runner)
        return ObjectIdentifier(runner)
    }

    func assertReports(_ expected: [DataValidationEvent], from runner: ObjectIdentifier) {
        let events = ArgumentCaptor<DataValidationEvent>()
        verify(observer, times(expected.count)).didObserveValidation(events.capture(), runner: equal(to: runner))
        XCTAssertEqual(events.allValues, expected)
    }
}
