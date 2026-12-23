import UIKit
import UIKit_iOS

extension UIView {
    func insertSwapBackground() {
        let backgroundView = MultigradientView.background

        insertSubview(backgroundView, at: 0)
        backgroundView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
    }
}

extension RoundedButton {
    static func swapCloseButton() -> RoundedButton {
        let size = SwapCloseButtonConstants.size
        let button = RoundedButton()
        button.applyIconStyle()
        button.imageWithTitleView?.iconImage = R.image.iconClose()?.tinted(with: R.color.colorIconPrimary()!)
        button.roundedBackgroundView?.fillColor = R.color.colorChipsBackground()!
        button.roundedBackgroundView?.highlightedFillColor = R.color.colorChipsBackground()!
        button.roundedBackgroundView?.cornerRadius = size / 2
        button.snp.makeConstraints { $0.size.equalTo(size) }

        return button
    }
}

enum SwapCloseButtonConstants {
    static let size: CGFloat = 44
}

extension UIBarButtonItem {
    static func swapCloseButton(for controller: UIViewController) -> UIBarButtonItem {
        let button = RoundedButton.swapCloseButton()
        button.addAction(UIAction { [weak controller] _ in
            controller?.presentingViewController?.dismiss(animated: true)
        }, for: .touchUpInside)

        let item = UIBarButtonItem(customView: button)
        item.applyNoLiquidGlassStyle()
        return item
    }
}
