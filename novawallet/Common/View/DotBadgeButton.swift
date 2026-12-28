import UIKit
import UIKit_iOS

final class DotBadgeButton: RoundedButton {
    let dotView: RoundedView = .create {
        $0.applyFilledBackgroundStyle()
        $0.fillColor = R.color.colorButtonBackgroundPrimary()!
        $0.highlightedFillColor = R.color.colorButtonBackgroundPrimary()!
        $0.strokeColor = R.color.colorSecondaryScreenBackground()!
        $0.highlightedStrokeColor = R.color.colorSecondaryScreenBackground()!
        $0.strokeWidth = Constants.dotStrokeWidth
        $0.cornerRadius = Constants.dotSize / 2
        $0.isUserInteractionEnabled = false
        $0.isHidden = true
    }

    init(icon: UIImage?) {
        super.init(frame: CGRect(origin: .zero, size: Constants.defaultSize))

        applyIconStyle()
        imageWithTitleView?.iconImage = icon

        addSubview(dotView)
        dotView.snp.makeConstraints {
            $0.size.equalTo(Constants.dotSize)
            $0.top.equalToSuperview().inset(Constants.dotTopInset)
            $0.trailing.equalToSuperview().inset(Constants.dotTrailingInset)
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func bind(isDotVisible: Bool) {
        dotView.isHidden = !isDotVisible
    }
}

private extension DotBadgeButton {
    enum Constants {
        static let defaultSize = CGSize(width: 44, height: 44)
        static let dotSize: CGFloat = 14
        static let dotStrokeWidth: CGFloat = 2
        static let dotTopInset: CGFloat = 1
        static let dotTrailingInset: CGFloat = 1
    }
}
