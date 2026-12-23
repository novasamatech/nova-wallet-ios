import UIKit

final class SwapHistoryViewLayout: UIView {
    let tableView: UITableView = .create {
        $0.backgroundColor = .clear
        $0.separatorStyle = .none
        $0.sectionHeaderTopPadding = 0
        $0.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: Constants.bottomInset, right: 0)
        $0.registerClassForCell(HistoryItemTableViewCell.self)
    }

    let filterButton = DotBadgeButton(icon: R.image.iconFilter()?.tinted(with: R.color.colorIconPrimary()!))

    let connectionView: InlineAlertView = .create {
        $0.apply(style: .warning)
        $0.isHidden = true
    }

    override init(frame: CGRect) {
        super.init(frame: frame)

        backgroundColor = R.color.colorSecondaryScreenBackground()
        insertSwapBackground()

        addSubview(connectionView)
        connectionView.snp.makeConstraints {
            $0.top.equalTo(safeAreaLayoutGuide).inset(Constants.messageTopInset)
            $0.leading.trailing.equalToSuperview().inset(UIConstants.horizontalInset)
        }

        addSubview(tableView)
        tableView.snp.makeConstraints { $0.edges.equalToSuperview() }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func bind(connectionMessage: String?) {
        connectionView.contentView.detailsLabel.text = connectionMessage
        connectionView.isHidden = connectionMessage == nil

        tableView.snp.remakeConstraints {
            $0.leading.trailing.bottom.equalToSuperview()

            if connectionMessage != nil {
                $0.top.equalTo(connectionView.snp.bottom).offset(Constants.messageBottomSpacing)
            } else {
                $0.top.equalToSuperview()
            }
        }
    }
}

extension SwapHistoryViewLayout {
    enum Constants {
        static let cellHeight: CGFloat = 56
        static let sectionHeight: CGFloat = 37
        static let bottomInset: CGFloat = 16
        static let messageTopInset: CGFloat = 8
        static let messageBottomSpacing: CGFloat = 8
    }
}
