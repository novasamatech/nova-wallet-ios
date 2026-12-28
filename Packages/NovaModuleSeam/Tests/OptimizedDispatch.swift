import Foundation
import NovaModuleSeam

// Compile outside XCTest. Enabling testability masks the Swift 6.4.4 miscompilation.
@ModuleSeam
protocol PresenterProtocol: AnyObject {
    func setup()
}

extension PresenterProtocolSeam: PresenterProtocolForwarding {}

final class Presenter: PresenterProtocol {
    @inline(never) func setup() {
        guard self === presenter else {
            print("setup() received the seam instead of the presenter")
            exit(1)
        }
    }
}

final class Observer: PresenterProtocolObserver {
    var phases: [ModuleSeamPhase] = []

    func observe(_: PresenterProtocolCall, phase: ModuleSeamPhase) {
        phases.append(phase)
    }
}

final class View {
    let presenter: PresenterProtocol

    init(presenter: PresenterProtocol) {
        self.presenter = presenter
    }

    @inline(never) func load() {
        presenter.setup()
    }
}

let presenter = Presenter()
let observer = Observer()
let scope = ModuleSeamScope(observer: observer)
let seam = PresenterProtocolSeam(presenter, scope: scope, role: .anchor)
View(presenter: seam).load()
precondition(observer.phases == [.will, .did])
