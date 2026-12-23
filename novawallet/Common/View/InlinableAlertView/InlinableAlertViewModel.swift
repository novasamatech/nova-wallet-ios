import Foundation
import UIKit

extension InlinableAlertView {
    struct Model {
        let type: AlertType
        let title: String
        let learnMore: LearnMoreViewModel
        let icon: UIImage?
    }
}

extension InlinableAlertView.Model {
    enum AlertType {
        case watchOnlyAssetList
    }
}
