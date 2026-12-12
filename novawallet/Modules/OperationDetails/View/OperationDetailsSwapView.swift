import UIKit

struct OperationSwapDetailsViewModel {
    let assetIn: SwapAssetAmountViewModel
    let assetOut: SwapAssetAmountViewModel
    var isReceiveFinal = true
    var steps: [SwapExecutionStepViewModel] = []
    var connectionMessage: String?
    var message: String?
    let rate: String
    var route: [SwapRouteItemView.ItemViewModel] = []
    let fee: BalanceViewModelProtocol?
    let wallet: WalletAccountViewModel?
    var recipient: SwapOperationRecipientViewModel?
    var exchangeId: String?
    var depositAddress: String?
    let transactionHash: String?
    var payoutHash: String?
    var refundHash: String?
}

final class OperationDetailsSwapView: LocalizableView {
    let pairsView = SwapPairView()
    let stepsView = SwapExecutionStepsView()
    let connectionView = InlineAlertView.warning()
    let messageView = InlineAlertView.warning()
    let detailsTableView = StackTableView()
    let walletTableView = StackTableView()
    let transactionTableView = StackTableView()

    let rateCell: SwapInfoViewCell = .create {
        $0.titleButton.imageWithTitleView?.titleColor = R.color.colorTextSecondary()
        $0.titleButton.imageWithTitleView?.titleFont = .regularFootnote
    }

    let routeCell = SwapRouteViewCell()
    let networkFeeCell = SwapNetworkFeeViewCell()

    let walletCell = StackTableCell()

    let accountCell: StackInfoTableCell = .create {
        $0.detailsLabel.lineBreakMode = .byTruncatingMiddle
    }

    let recipientCell = StackTitleMultiValueCell()

    let exchangeIdCell: StackInfoTableCell = .create {
        $0.accessoryImageView.image = R.image.iconCopy()?.tinted(with: R.color.colorIconSecondary()!)
    }

    let depositAddressCell: StackInfoTableCell = .create { $0.detailsLabel.lineBreakMode = .byTruncatingMiddle }
    let transactionHashCell: StackInfoTableCell = .create { $0.detailsLabel.lineBreakMode = .byTruncatingMiddle }
    let payoutHashCell: StackInfoTableCell = .create { $0.detailsLabel.lineBreakMode = .byTruncatingMiddle }
    let refundHashCell: StackInfoTableCell = .create { $0.detailsLabel.lineBreakMode = .byTruncatingMiddle }

    var locale: Locale = .current {
        didSet {
            if locale != oldValue {
                setup(locale: locale)
            }
        }
    }

    private let stackView: UIStackView = .create {
        $0.axis = .vertical
        $0.spacing = 8
    }

    override init(frame: CGRect) {
        super.init(frame: frame)

        setupLayout()
        setup(locale: locale)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func bind(viewModel: OperationSwapDetailsViewModel) {
        pairsView.leftAssetView.bind(viewModel: viewModel.assetIn)
        pairsView.rigthAssetView.bind(viewModel: viewModel.assetOut)
        pairsView.leftAssetView.valueLabel.textColor = R.color.colorTextPrimary()
        pairsView.rigthAssetView.valueLabel.textColor = viewModel.isReceiveFinal
            ? R.color.colorTextPositive()
            : R.color.colorTextPrimary()

        stepsView.bind(viewModel: viewModel.steps, locale: locale)
        stepsView.isHidden = viewModel.steps.isEmpty

        connectionView.contentView.detailsLabel.text = viewModel.connectionMessage
        connectionView.isHidden = viewModel.connectionMessage == nil

        messageView.contentView.detailsLabel.text = viewModel.message
        messageView.isHidden = viewModel.message == nil

        bindDetails(viewModel)
        bindWallet(viewModel)
        bindTransactions(viewModel)
    }
}

private extension OperationDetailsSwapView {
    func bindDetails(_ viewModel: OperationSwapDetailsViewModel) {
        rateCell.bind(loadableViewModel: .loaded(value: viewModel.rate))
        routeCell.bind(loadableRouteViewModel: .loaded(value: viewModel.route))

        if let fee = viewModel.fee {
            networkFeeCell.bind(loadableViewModel: .loaded(value: .init(isEditable: false, balanceViewModel: fee)))
        }

        fill(detailsTableView, with: [
            (rateCell, true),
            (routeCell, !viewModel.route.isEmpty),
            (networkFeeCell, viewModel.fee != nil)
        ])
    }

    func bindWallet(_ viewModel: OperationSwapDetailsViewModel) {
        if let wallet = viewModel.wallet {
            walletCell.bind(viewModel: .init(details: wallet.walletName ?? "", imageViewModel: wallet.walletIcon))
            accountCell.bind(viewModel: .init(details: wallet.address, imageViewModel: wallet.addressIcon))
        }

        if let recipient = viewModel.recipient {
            recipientCell.rowContentView.valueView.bind(topValue: recipient.walletName, bottomValue: recipient.details)
        }

        fill(walletTableView, with: [
            (walletCell, viewModel.wallet != nil),
            (accountCell, viewModel.wallet != nil),
            (recipientCell, viewModel.recipient != nil)
        ])
    }

    func bindTransactions(_ viewModel: OperationSwapDetailsViewModel) {
        let rows: [(StackInfoTableCell, String?)] = [
            (exchangeIdCell, viewModel.exchangeId),
            (depositAddressCell, viewModel.depositAddress),
            (transactionHashCell, viewModel.transactionHash),
            (payoutHashCell, viewModel.payoutHash),
            (refundHashCell, viewModel.refundHash)
        ]

        rows.forEach { cell, value in
            value.map { cell.bind(details: $0) }
        }

        fill(transactionTableView, with: rows.map { ($0.0, $0.1 != nil) })
    }

    func fill(_ tableView: StackTableView, with rows: [(StackTableViewCellProtocol, Bool)]) {
        tableView.clear()
        rows.filter(\.1).forEach { tableView.addArrangedSubview($0.0) }
        tableView.isHidden = rows.allSatisfy { !$0.1 }
    }

    func setup(locale: Locale) {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable

        rateCell.titleButton.imageWithTitleView?.title = strings.swapsSetupDetailsRate()
        routeCell.titleButton.imageWithTitleView?.title = strings.swapsDetailsRoute()
        networkFeeCell.titleButton.imageWithTitleView?.title = strings.commonNetworkFee()
        rateCell.titleButton.invalidateLayout()
        routeCell.titleButton.invalidateLayout()
        networkFeeCell.titleButton.invalidateLayout()

        walletCell.titleLabel.text = strings.commonWallet()
        accountCell.titleLabel.text = strings.commonAccount()
        recipientCell.titleLabel.text = strings.commonRecipient()
        exchangeIdCell.titleLabel.text = strings.swapsExchangeId()
        depositAddressCell.titleLabel.text = strings.swapsExchangeDepositAddress()
        transactionHashCell.titleLabel.text = strings.commonTxId()
        payoutHashCell.titleLabel.text = strings.swapsExchangePayoutTransaction()
        refundHashCell.titleLabel.text = strings.swapsExchangeRefundTransaction()
    }

    func setupLayout() {
        addSubview(stackView)
        stackView.snp.makeConstraints { $0.edges.equalToSuperview() }

        [
            pairsView,
            stepsView,
            connectionView,
            messageView,
            detailsTableView,
            walletTableView,
            transactionTableView
        ].forEach {
            stackView.addArrangedSubview($0)
        }
    }
}
