// Analytics capture kit, core. Holds one assembled module for a scenario.
// Only the entry (the presenter, or its anchor seam) and the view are held strongly, as the view
// controller would hold them; output, interactor and wireframe are weak so they die with the
// module. The probe watches the presenter and the analytics companion for leaks after release.

import Foundation

final class CaptureModule<Entry, Output, View: AnyObject, Interactor: AnyObject, Wireframe: AnyObject> {
    let view: View
    let presenterEntry: Entry
    let probe: CaptureLeakProbe

    private weak var outputObject: AnyObject?
    private(set) weak var interactor: Interactor?
    private(set) weak var wireframe: Wireframe?

    var output: Output {
        outputObject as! Output
    }

    init(
        view: View,
        presenterEntry: Entry,
        output: AnyObject,
        interactor: Interactor,
        wireframe: Wireframe,
        presenter: AnyObject,
        companion: AnyObject? = nil
    ) {
        self.view = view
        self.presenterEntry = presenterEntry
        outputObject = output
        self.interactor = interactor
        self.wireframe = wireframe
        probe = CaptureLeakProbe(presenter: presenter, companion: companion)
    }
}

final class CaptureLeakProbe {
    private weak var presenter: AnyObject?
    private weak var companion: AnyObject?

    init(presenter: AnyObject, companion: AnyObject?) {
        self.presenter = presenter
        self.companion = companion
    }

    var leaks: [String] {
        [presenter.map { _ in "presenter" }, companion.map { _ in "companion" }].compactMap { $0 }
    }
}
