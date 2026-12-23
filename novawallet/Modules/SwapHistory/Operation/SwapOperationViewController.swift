import UIKit
import Foundation_iOS

final class SwapOperationViewController: UIViewController, ViewHolder {
    typealias RootViewType = OperationDetailsViewLayout

    let presenter: SwapOperationPresenterProtocol

    private var detailsView: OperationDetailsSwapView?
    private var rowControls: [(control: UIControl, row: SwapOperationRow)] = []

    init(presenter: SwapOperationPresenterProtocol, localizationManager: LocalizationManagerProtocol) {
        self.presenter = presenter

        super.init(nibName: nil, bundle: nil)

        self.localizationManager = localizationManager
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let layout = OperationDetailsViewLayout()
        layout.insertSwapBackground()
        layout.containerView.stackView.layoutMargins.bottom = 24
        view = layout
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        navigationItem.leftBarButtonItem = .swapCloseButton(for: self)
        setupDetailsView()

        presenter.setup()
    }
}

private extension SwapOperationViewController {
    func setupDetailsView() {
        let detailsView: OperationDetailsSwapView = rootView.setupLocalizableView()
        detailsView.pairsView.showArrowCutout()
        detailsView.locale = selectedLocale
        self.detailsView = detailsView

        rowControls = [
            (detailsView.rateCell, .rate),
            (detailsView.routeCell, .route),
            (detailsView.networkFeeCell, .networkFee),
            (detailsView.accountCell, .account),
            (detailsView.recipientCell, .recipient),
            (detailsView.exchangeIdCell, .exchangeId),
            (detailsView.depositAddressCell, .depositAddress),
            (detailsView.transactionHashCell, .depositHash),
            (detailsView.payoutHashCell, .payoutHash),
            (detailsView.refundHashCell, .refundHash)
        ]

        rowControls.forEach { $0.control.addTarget(self, action: #selector(actionRow(_:)), for: .touchUpInside) }
    }

    func applyHeader(from viewModel: SwapOperationViewModel) {
        rootView.timeLabel.text = viewModel.time
        rootView.timeLabel.sizeToFit()
        navigationItem.titleView = rootView.timeLabel

        rootView.iconView.bind(
            viewModel: R.image.iconSwap().map { StaticImageViewModel(image: $0) },
            settings: ImageViewModelSettings(
                targetSize: OperationDetailsViewLayout.Constants.imageSize,
                cornerRadius: nil,
                tintColor: R.color.colorIconSecondary()
            )
        )

        rootView.amountLabel.text = viewModel.amount.amount
        rootView.amountLabel.textColor = [.completed, .refunded].contains(viewModel.status)
            ? R.color.colorTextPrimary()
            : R.color.colorTextSecondary()
        rootView.priceLabel.text = viewModel.amount.price

        let status = SwapOperationStatusViewModel(
            status: viewModel.status,
            locale: selectedLocale,
            showsStages: !viewModel.details.steps.isEmpty
        )
        rootView.statusView.detailsLabel.text = status.title.uppercased()
        rootView.statusView.detailsLabel.textColor = status.color
        rootView.statusView.imageView.image = status.icon
    }

    func applyAction(from viewModel: SwapOperationViewModel) {
        let strings = R.string(preferredLanguages: selectedLocale.rLanguages).localizable

        switch viewModel.action {
        case .repeatOperation:
            setupActionButton(title: strings.commonActionRepeatOperation())
        case .contactSupport:
            setupActionButton(title: strings.swapsExchangeContactSupport())
        case .none:
            rootView.removeActionButton()
        }
    }

    func setupActionButton(title: String) {
        let button = rootView.setupActionButton()
        button.imageWithTitleView?.title = title
        button.invalidateLayout()
        button.removeTarget(self, action: nil, for: .touchUpInside)
        button.addTarget(self, action: #selector(actionMain), for: .touchUpInside)
    }

    @objc func actionRow(_ sender: UIControl) {
        guard let row = rowControls.first(where: { $0.control === sender })?.row else {
            return
        }

        presenter.select(row: row)
    }

    @objc func actionMain() {
        presenter.performAction()
    }
}

extension SwapOperationViewController: SwapOperationViewProtocol {
    func didReceive(viewModel: SwapOperationViewModel) {
        applyHeader(from: viewModel)
        detailsView?.locale = selectedLocale
        detailsView?.bind(viewModel: viewModel.details)
        applyAction(from: viewModel)
    }
}

extension SwapOperationViewController: Localizable {
    func applyLocalization() {}
}
