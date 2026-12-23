import UIKit
import UIKit_iOS

final class SwapPairView: UIView {
    let leftAssetView = SwapElementView()
    let rigthAssetView = SwapElementView()

    private lazy var stackView = SwapPairCardStack(arrangedSubviews: [leftAssetView, rigthAssetView])

    let arrowView: RoundedButton = .create {
        $0.imageWithTitleView?.iconImage = R.image.iconForward()
        $0.roundedBackgroundView?.apply(style: .icon)
        $0.roundedBackgroundView?.fillColor = R.color.colorSecondaryScreenBackground()!
        $0.roundedBackgroundView?.cornerRadius = 24
        $0.isUserInteractionEnabled = false
    }

    override init(frame: CGRect) {
        super.init(frame: frame)

        backgroundColor = .clear

        setupLayout()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showArrowCutout() {
        stackView.arrowSize = SwapReviewPairView.Constants.arrowSize
        arrowView.roundedBackgroundView?.fillColor = .clear
    }

    private func setupLayout() {
        stackView.distribution = .fillEqually
        stackView.spacing = SwapReviewPairView.Constants.cardsSpacing
        addSubview(stackView)
        addSubview(arrowView)

        stackView.snp.makeConstraints {
            $0.edges.equalToSuperview()
        }

        arrowView.snp.makeConstraints {
            $0.center.equalTo(stackView.snp.center)
        }
    }

    override var intrinsicContentSize: CGSize {
        CGSize(
            width: UIView.noIntrinsicMetric,
            height: max(
                leftAssetView.intrinsicContentSize.height,
                rigthAssetView.intrinsicContentSize.height
            )
        )
    }
}

final class SwapPairCardStack: UIStackView {
    var arrowSize: CGFloat = 0 {
        didSet { setNeedsLayout() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        guard arrowSize > 0 else {
            layer.mask = nil
            return
        }

        let cutout = CGRect(
            x: bounds.midX - arrowSize / 2,
            y: bounds.midY - arrowSize / 2,
            width: arrowSize,
            height: arrowSize
        )
        let path = UIBezierPath(rect: bounds)
        path.append(UIBezierPath(ovalIn: cutout))

        let mask = CAShapeLayer()
        mask.fillRule = .evenOdd
        mask.path = path.cgPath
        layer.mask = mask
    }
}
