import NovaModuleSeam
import XCTest

@ModuleSeam protocol ProbeAlerting: AnyObject { func alert(_ text: String) }
@ModuleSeam(refining: ProbeAlerting.self) protocol ProbeRetrying { func retry(after action: @escaping () -> Void) }
extension ProbeRetrying where Self: ProbeAlerting { func retry(after action: @escaping () -> Void) { alert("retry"); action() } }
@ModuleSeam protocol ProbeScreen: ProbeAlerting, ProbeRetrying {}
extension ProbeScreenSeam: ProbeScreenForwarding {}

private final class ProbeRecorder: ProbeScreen, ProbeRetryingObserver {
    var log: [String] = []
    weak var boundScope: ModuleSeamScope?
    func alert(_ text: String) { log.append(text); boundScope = ModuleSeamScope.current }
    func observe(_: ProbeRetryingCall, phase: ModuleSeamPhase) { log.append("\(phase)") }
}

final class ModuleSeamForwardingTests: XCTestCase {
    func testInheritedAndRefiningParentsForwardThroughTheSeam() {
        let recorder = ProbeRecorder()
        let scope = ModuleSeamScope(observer: recorder)
        var fired = false
        ProbeScreenSeam(recorder, scope: scope, role: .member).retry { fired = true }
        XCTAssertEqual(recorder.log, ["will", "retry", "did"])
        XCTAssertTrue(recorder.boundScope === scope)
        XCTAssertNil(ModuleSeamScope.current)
        XCTAssertTrue(fired)
    }

    func testOverloadsWithSharedLeadingLabelsUseTheFirstDistinctLabel() {
        let recorder = FeeAlertRecorder()
        let seam = ProbeFeeAlertSeam(recorder, scope: ModuleSeamScope(observer: recorder), role: .anchor)
        seam.present(from: "view", fee: 1) { recorder.log.append("apply") }
        seam.present(from: "view", fee: 2, getToken: true)
        XCTAssertEqual(recorder.log, ["max", "apply", "token", "offer true"])
    }

    func testWeakMemberStopsForwardingOnceTheTargetIsReleased() throws {
        var target: ProbeRecorder? = ProbeRecorder()
        weak let releasedTarget = target
        let seam = try ProbeScreenSeam(XCTUnwrap(target), scope: ModuleSeamScope(observer: nil), role: .weakMember)
        target = nil
        seam.alert("x")
        XCTAssertNil(releasedTarget)
    }

    func testTaskStartedInsideABindingDoesNotKeepTheScopeAlive() async {
        var scope: ModuleSeamScope? = ModuleSeamScope(observer: nil)
        weak let releasedScope = scope
        let (gate, opener) = AsyncStream<Void>.makeStream()
        let task = ModuleSeamScope.withCurrent(scope) { Task { for await _ in gate {}; return ModuleSeamScope.current } }
        scope = nil
        XCTAssertNil(releasedScope)
        opener.finish()
        let current = await task.value
        XCTAssertNil(current)
    }
}

@ModuleSeam protocol ProbeFeeAlert {
    func present(from view: String, fee: Int, maxClosure: @escaping () -> Void)
    func present(from view: String, fee: Int, getToken: Bool)
}

extension ProbeFeeAlertSeam: ProbeFeeAlertForwarding {}

private final class FeeAlertRecorder: ProbeFeeAlert, ProbeFeeAlertObserver {
    var log: [String] = []
    func present(from _: String, fee _: Int, maxClosure: @escaping () -> Void) { maxClosure() }
    func present(from _: String, fee _: Int, getToken: Bool) { log.append("offer \(getToken)") }

    func observe(_ call: ProbeFeeAlertCall, phase: ModuleSeamPhase) {
        guard phase == .will else { return }
        switch call {
        case .presentMaxClosure: log.append("max")
        case .presentGetToken: log.append("token")
        }
    }
}
