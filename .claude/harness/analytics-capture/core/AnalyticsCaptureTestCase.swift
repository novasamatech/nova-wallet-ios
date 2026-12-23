// Analytics capture kit, core. Applied temporarily by bin/apply.sh, never committed into a target.
// Subclass AnalyticsCaptureTestCase, build the module inside `scenario`'s make closure and drive
// it with `step`. Every analytics event sent between two steps is printed under the later step.

import Cuckoo
import NovaAnalytics
import XCTest
@testable import novawallet

class AnalyticsCaptureTestCase: XCTestCase {
    private let recorder = CaptureRecorder()
    private var stepIndex = 0

    override func setUp() {
        super.setUp()

        let facade = MockAnalyticsServiceFacadeProtocol()
            .withEnabledDefaultImplementation(NoOpAnalyticsServiceFacade.shared)
        let recorder = self.recorder

        stub(facade) { stub in
            when(stub.track(any())).then { (event: AnalyticsEvent) in
                recorder.append(CaptureEventFormatter.line(for: event))
            }

            when(stub.trackAndFlush(any(), reason: any(), completion: any())).then { event, _, completion in
                recorder.append(CaptureEventFormatter.line(for: event))
                completion()
            }
        }

        CaptureRecorder.current = recorder
        AnalyticsFacadeFactory.captureFacade = facade
    }

    override func tearDown() {
        AnalyticsFacadeFactory.captureFacade = nil
        CaptureRecorder.current = nil

        super.tearDown()
    }

    /// Prints `## <test>`, records `make` as step 1, runs `drive`, records `release` as the last
    /// step and prints `LEAK presenter|companion` (and fails) when either outlives the module.
    func scenario<Entry, Output, View: AnyObject, Interactor: AnyObject, Wireframe: AnyObject>(
        _ make: () -> CaptureModule<Entry, Output, View, Interactor, Wireframe>,
        drive: (CaptureModule<Entry, Output, View, Interactor, Wireframe>) -> Void
    ) {
        CaptureOutput.emit("## \(name)")

        stepIndex = 0
        _ = recorder.drain()

        var module: CaptureModule<Entry, Output, View, Interactor, Wireframe>?

        step("make") { module = make() }

        let probe = module!.probe

        drive(module!)

        step("release") {
            autoreleasepool {
                module = nil
            }
        }

        for leaked in probe.leaks {
            CaptureOutput.emit("LEAK \(leaked)")
            XCTFail("\(leaked) outlived the released module")
        }
    }

    /// Runs one drive action, drains the main queue, then prints `STEP <n> <label>` followed by
    /// every EVENT and NAV line the action produced.
    func step(_ label: String, _ action: () -> Void) {
        action()
        drainMainQueue()

        stepIndex += 1

        CaptureOutput.emit("STEP \(stepIndex) \(label)")
        recorder.drain().forEach { CaptureOutput.emit($0) }
    }

    func drainMainQueue() {
        for _ in 0 ..< 3 {
            let drained = expectation(description: "main queue drained")
            DispatchQueue.main.async { drained.fulfill() }
            wait(for: [drained], timeout: 5)
        }
    }
}
