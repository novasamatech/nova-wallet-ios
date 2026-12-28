import UIKit
import SnapKit

final class WalletHistoryFilterViewLayout: UIView {
    let tableView: UITableView

    let applyButton: TriangularedButton = {
        let button = TriangularedButton()
        button.applyDefaultStyle()
        return button
    }()

    init(grouped: Bool) {
        tableView = UITableView(frame: .zero, style: grouped ? .insetGrouped : .plain)

        super.init(frame: .zero)

        tableView.tableFooterView = UIView()
        tableView.backgroundColor = .clear
        tableView.separatorColor = R.color.colorDivider()

        if grouped {
            tableView.separatorStyle = .none
            tableView.sectionFooterHeight = 8
            tableView.sectionHeaderTopPadding = 0
            tableView.directionalLayoutMargins = .init(
                top: 0,
                leading: UIConstants.horizontalInset,
                bottom: 0,
                trailing: UIConstants.horizontalInset
            )
        }

        configure()
        setupLayout()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configure() {
        backgroundColor = R.color.colorSecondaryScreenBackground()
    }

    private func setupLayout() {
        addSubview(tableView)

        tableView.snp.makeConstraints { make in
            make.bottom.leading.trailing.equalToSuperview()
            make.top.equalTo(safeAreaLayoutGuide)
        }

        addSubview(applyButton)

        applyButton.snp.makeConstraints { make in
            make.leading.trailing.equalToSuperview().inset(UIConstants.horizontalInset)
            make.bottom.equalTo(safeAreaLayoutGuide).inset(UIConstants.actionBottomInset)
            make.height.equalTo(UIConstants.actionHeight)
        }
    }
}
