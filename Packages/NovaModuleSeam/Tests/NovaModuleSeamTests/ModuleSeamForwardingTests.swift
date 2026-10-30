import NovaModuleSeam
import XCTest

@ModuleSeam protocol ProbeAlerting: AnyObject { func alert(_ text: String) }
@ModuleSeam(refining: ProbeAlerting.self) protocol ProbeRetrying { func retry(after action: @escaping () -> Void) }
extension ProbeRetrying where Self: ProbeAlerting { func retry(after action: @escaping () -> Void) { alert("retry"); action() } }
@ModuleSeam protocol ProbeScreen: ProbeAlerting, ProbeRetrying {}

private final class ProbeRecorder: ProbeScreen, ProbeRetryingObserver {
    var log: [String] = []
    func alert(_ text: String) { log.append(text) }
    func observe(_: ProbeRetryingCall, phase: ModuleSeamPhase) { log.append("\(phase)") }
}

final class ModuleSeamForwardingTests: XCTestCase {
    func testInheritedAndRefiningParentsForwardThroughTheSeam() {
        let target = ProbeRecorder()
        let observer = ProbeRecorder()
        var fired = false
        ProbeScreenSeam(target, scope: ModuleSeamScope(observer: observer), role: .member).retry { fired = true }
        XCTAssertEqual(target.log, ["retry"])
        XCTAssertTrue(fired)
        XCTAssertEqual(observer.log, ["will", "did"])
    }

    func testWeakMemberStopsForwardingOnceTheTargetIsReleased() throws {
        var target: ProbeRecorder? = ProbeRecorder()
        weak let releasedTarget = target
        let seam = try ProbeScreenSeam(XCTUnwrap(target), scope: ModuleSeamScope(observer: nil), role: .weakMember)
        target = nil
        seam.alert("x")
        XCTAssertNil(releasedTarget)
    }
}
