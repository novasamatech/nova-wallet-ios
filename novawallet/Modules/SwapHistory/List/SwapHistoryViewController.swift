import UIKit
import UIKit_iOS
import Foundation_iOS

final class SwapHistoryViewController: UIViewController, ViewHolder, EmptyStateViewOwnerProtocol {
    typealias RootViewType = SwapHistoryViewLayout

    let presenter: SwapHistoryPresenterProtocol

    var emptyStateDelegate: EmptyStateDelegate { self }
    var emptyStateDataSource: EmptyStateDataSource { self }

    private let emptyStateContent = WalletEmptyStateDataSource.swapHistory
    private var sections: [TransactionSectionModel] = []
    private var isLoaded = false

    init(presenter: SwapHistoryPresenterProtocol, localizationManager: LocalizationManagerProtocol) {
        self.presenter = presenter

        super.init(nibName: nil, bundle: nil)

        self.localizationManager = localizationManager
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = SwapHistoryViewLayout()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        setupNavigationItems()
        setupTableView()
        setupLocalization()

        presenter.setup()
    }
}

private extension SwapHistoryViewController {
    func setupNavigationItems() {
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            image: R.image.iconClose(),
            style: .plain,
            target: self,
            action: #selector(actionClose)
        )

        rootView.filterButton.addTarget(self, action: #selector(actionFilter), for: .touchUpInside)
        navigationItem.rightBarButtonItem = UIBarButtonItem(customView: rootView.filterButton)
    }

    func setupTableView() {
        rootView.tableView.dataSource = self
        rootView.tableView.delegate = self
    }

    func setupLocalization() {
        title = R.string(preferredLanguages: selectedLocale.rLanguages).localizable.walletHistoryTitle_v190()
    }

    @objc func actionClose() {
        presenter.close()
    }

    @objc func actionFilter() {
        presenter.showFilter()
    }
}

extension SwapHistoryViewController: UITableViewDataSource {
    func numberOfSections(in _: UITableView) -> Int {
        sections.count
    }

    func tableView(_: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].items.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell: HistoryItemTableViewCell = tableView.dequeueReusableCell(for: indexPath)

        if case let .transaction(viewModel) = sections[indexPath.section].items[indexPath.row] {
            cell.bind(transactionModel: viewModel)
        }

        return cell
    }
}

extension SwapHistoryViewController: UITableViewDelegate {
    func tableView(_: UITableView, heightForRowAt _: IndexPath) -> CGFloat {
        SwapHistoryViewLayout.Constants.cellHeight
    }

    func tableView(_: UITableView, heightForHeaderInSection _: Int) -> CGFloat {
        SwapHistoryViewLayout.Constants.sectionHeight
    }

    func tableView(_: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let headerView = TransactionHistoryHeaderView()
        headerView.bind(title: sections[section].title)
        return headerView
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        guard case let .transaction(viewModel) = sections[indexPath.section].items[indexPath.row] else {
            return
        }

        presenter.selectItem(with: viewModel.identifier)
    }
}

extension SwapHistoryViewController: SwapHistoryViewProtocol {
    func didReceive(sections: [TransactionSectionModel]) {
        self.sections = sections
        isLoaded = true

        rootView.tableView.reloadData()
        reloadEmptyState(animated: false)
    }

    func didReceive(isFilterActive: Bool) {
        rootView.filterButton.bind(isDotVisible: isFilterActive)
    }

    func didReceive(connectionMessage: String?) {
        rootView.bind(connectionMessage: connectionMessage)
    }
}

extension SwapHistoryViewController: EmptyStateDataSource {
    var viewForEmptyState: UIView? { nil }
    var contentViewForEmptyState: UIView { rootView }
    var imageForEmptyState: UIImage? { emptyStateContent.imageForEmptyState }
    var titleForEmptyState: String? { emptyStateContent.titleForEmptyState }
    var titleColorForEmptyState: UIColor? { emptyStateContent.titleColorForEmptyState }
    var titleFontForEmptyState: UIFont? { emptyStateContent.titleFontForEmptyState }
    var verticalSpacingForEmptyState: CGFloat? { emptyStateContent.verticalSpacingForEmptyState }
    var trimStrategyForEmptyState: EmptyStateView.TrimStrategy { emptyStateContent.trimStrategyForEmptyState }
}

extension SwapHistoryViewController: EmptyStateDelegate {
    var shouldDisplayEmptyState: Bool { isLoaded && sections.isEmpty }
}

extension SwapHistoryViewController: Localizable {
    func applyLocalization() {
        if isViewLoaded {
            setupLocalization()
            reloadEmptyState(animated: false)
        }
    }
}

private extension WalletEmptyStateDataSource {
    static var swapHistory: WalletEmptyStateDataSource {
        let title = LocalizableResource { locale in
            R.string(preferredLanguages: locale.rLanguages).localizable.swapsHistoryEmpty()
        }

        let dataSource = WalletEmptyStateDataSource(titleResource: title, image: R.image.iconEmptyHistory())
        dataSource.localizationManager = LocalizationManager.shared

        return dataSource
    }
}
