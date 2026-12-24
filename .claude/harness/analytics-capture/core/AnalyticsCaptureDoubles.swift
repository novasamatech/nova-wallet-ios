// Analytics capture kit, core. Shared pieces for hand-written view and wireframe doubles.
// A wireframe double adopts CaptureAlertPresenting so alerts stay inspectable: `alerts.drop()`
// dismisses one, `alerts.tapPrimary()` runs its first action (a retry, for example).

import UIKit
import XCTest
@testable import novawallet

final class CaptureAlerts {
    private(set) var current: AlertPresentableViewModel?

    func record(_ viewModel: AlertPresentableViewModel) {
        current = viewModel
    }

    func drop() {
        current = nil
    }

    func tapPrimary(file: StaticString = #filePath, line: UInt = #line) {
        guard let alert = current else {
            XCTFail("no alert to tap", file: file, line: line)
            return
        }

        current = nil

        guard let action = alert.actions.first(where: { $0.handler != nil }) else {
            XCTFail("alert has no actionable button", file: file, line: line)
            return
        }

        action.handler?()
    }
}

protocol CaptureAlertPresenting: AlertPresentable {
    var alerts: CaptureAlerts { get }
}

extension CaptureAlertPresenting {
    func present(message: String?, title: String?, closeAction: String?, from _: ControllerBackedProtocol?) {
        alerts.record(AlertPresentableViewModel(title: title, message: message, actions: [], closeAction: closeAction))
    }

    func present(viewModel: AlertPresentableViewModel, style _: UIAlertController.Style, from _: ControllerBackedProtocol?) {
        alerts.record(viewModel)
    }
}

class CaptureViewDouble {
    let controller = UIViewController()
    let loadableContentView: UIView! = UIView()

    var isSetup: Bool { true }
    var shouldDisableInteractionWhenLoading: Bool { true }

    func didStartLoading() {}
    func didStopLoading() {}
}
