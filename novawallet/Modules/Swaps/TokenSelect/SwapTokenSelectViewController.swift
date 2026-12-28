import UIKit
import Foundation_iOS
import UIKit_iOS

final class SwapTokenSelectViewController: UIViewController, ViewHolder {
    typealias RootViewType = SwapTokenSelectViewLayout

    let presenter: SwapTokenSelectPresenterProtocol

    var keyboardHandler: KeyboardHandler?

    private var sections: [SwapTokenSelectSectionViewModel] = []
    private var listSignature: [String]?
    private var chipsSignature: [String]?
    private var emptyStateText: String?
    private var frontmostCheck: Timer?

    init(presenter: SwapTokenSelectPresenterProtocol, localizationManager: LocalizationManagerProtocol) {
        self.presenter = presenter
        super.init(nibName: nil, bundle: nil)

        self.localizationManager = localizationManager
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = SwapTokenSelectViewLayout()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        setupTableView()
        setupHandlers()
        setupLocalization()

        presenter.setup()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        setupKeyboardHandler()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        stopFrontmostCheck()
        presenter.didBecomeFrontmost()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        presenter.clearPendingSelection()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)

        stopFrontmostCheck()
        clearKeyboardHandler()
    }

    override func present(_ controller: UIViewController, animated: Bool, completion: (() -> Void)? = nil) {
        presenter.clearPendingSelection()
        super.present(controller, animated: animated, completion: completion)
    }
}

// MARK: Private

private extension SwapTokenSelectViewController {
    func stopFrontmostCheck() {
        frontmostCheck?.invalidate()
        frontmostCheck = nil
    }

    func setupTableView() {
        rootView.tableView.registerClassForCell(SwapTokenSelectTokenCell.self)
        rootView.tableView.registerClassForCell(SwapTokenSelectSkeletonCell.self)
        rootView.tableView.registerClassForCell(ModalPickerActionTableViewCell.self)
        rootView.tableView.registerHeaderFooterView(withClass: SwapTokenSelectSectionHeaderView.self)
        rootView.tableView.dataSource = self
        rootView.tableView.delegate = self
    }

    func setupHandlers() {
        rootView.closeButton.addTarget(self, action: #selector(actionClose), for: .touchUpInside)

        rootView.searchBar.textField.addTarget(
            self,
            action: #selector(actionSearchChanged),
            for: .editingChanged
        )

        rootView.searchBar.textField.delegate = self

        rootView.chipsView.onSelect = { [weak self] kind in
            self?.presenter.selectChip(kind)
            self?.scrollListToTop()
        }
    }

    func setupLocalization() {
        let placeholder = R.string(preferredLanguages: selectedLocale.rLanguages).localizable.assetsSearchPlaceholder()

        rootView.searchBar.textField.attributedPlaceholder = NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: R.color.colorButtonTextInactive()!,
                .font: UIFont.regularFootnote
            ]
        )
    }

    func apply(emptyStateText newText: String?) {
        guard newText != emptyStateText else {
            return
        }

        emptyStateText = newText
        reloadEmptyState(animated: false)
    }

    func apply(sections newSections: [SwapTokenSelectSectionViewModel]) {
        let newSignature = newSections.flatMap(\.signature)

        guard newSignature != listSignature else {
            sections = newSections
            return
        }

        let scrollToRetry = newSections.first?.isRetry == true && sections.first?.isRetry != true

        sections = newSections
        listSignature = newSignature
        rootView.tableView.reloadData()

        if scrollToRetry {
            scrollListToTop()
        }
    }

    @objc func actionClose() {
        presenter.close()
    }

    func scrollListToTop() {
        let tableView = rootView.tableView
        tableView.setContentOffset(CGPoint(x: 0, y: -tableView.adjustedContentInset.top), animated: false)
    }

    @objc func actionSearchChanged() {
        presenter.search(query: rootView.searchBar.textField.text ?? "")
        scrollListToTop()
    }
}

// MARK: SwapTokenSelectViewProtocol

extension SwapTokenSelectViewController: SwapTokenSelectViewProtocol {
    var isFrontmost: Bool { viewIfLoaded?.window != nil && presentedViewController == nil && !isBeingDismissed }

    func didReceive(title: String) {
        rootView.titleLabel.text = title
    }

    func didReceive(chips: [SwapTokenSelectChipViewModel]) {
        let newSignature = chips.map(\.signature)

        guard newSignature != chipsSignature else {
            return
        }

        chipsSignature = newSignature
        rootView.chipsView.bind(viewModels: chips)
    }

    func didReceive(list: SwapTokenSelectListViewModel) {
        switch list {
        case .loading:
            apply(emptyStateText: nil)
            apply(sections: [.loadingPlaceholder])
        case let .empty(text):
            apply(emptyStateText: text)
            apply(sections: [])
        case let .sections(sections):
            apply(emptyStateText: nil)
            apply(sections: sections)
        }
    }

    func notifyWhenFrontmost() {
        // Custom sheets can dismiss without another viewDidAppear on the picker.
        guard frontmostCheck == nil, viewIfLoaded?.window != nil else { return }

        frontmostCheck = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }

            guard presentedViewController == nil, transitionCoordinator == nil else { return }

            stopFrontmostCheck()
            presenter.didBecomeFrontmost()
        }
    }

    func didCompleteNetworkSelection() {
        rootView.chipsView.scrollToSelection()
        scrollListToTop()
    }
}

// MARK: UITableViewDataSource

extension SwapTokenSelectViewController: UITableViewDataSource {
    func numberOfSections(in _: UITableView) -> Int {
        sections.count
    }

    func tableView(_: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].rows.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch sections[indexPath.section].rows[indexPath.row] {
        case let .token(viewModel):
            let cell = tableView.dequeueReusableCellWithType(SwapTokenSelectTokenCell.self, forIndexPath: indexPath)
            cell.bind(viewModel: viewModel)
            return cell
        case let .retry(viewModel):
            let cell = tableView.dequeueReusableCellWithType(
                ModalPickerActionTableViewCell.self,
                forIndexPath: indexPath
            )
            cell.bind(viewModel: viewModel)
            return cell
        case .loading:
            return tableView.dequeueReusableCellWithType(SwapTokenSelectSkeletonCell.self, forIndexPath: indexPath)
        }
    }
}

// MARK: UITableViewDelegate

extension SwapTokenSelectViewController: UITableViewDelegate {
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let title = sections[section].title

        guard !title.isEmpty else {
            return nil
        }

        let headerView: SwapTokenSelectSectionHeaderView = tableView.dequeueReusableHeaderFooterView()
        headerView.bind(title: title, subtitle: sections[section].subtitle)
        return headerView
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        let sectionViewModel = sections[section]

        guard !sectionViewModel.title.isEmpty else {
            return 0
        }

        return SwapTokenSelectSectionHeaderView.height(
            for: sectionViewModel.subtitle,
            width: tableView.bounds.width
        )
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        switch sections[indexPath.section].rows[indexPath.row] {
        case let .token(viewModel):
            presenter.selectToken(with: viewModel.chainAssetId)
        case .loading, .retry:
            presenter.retryRoutes()
        }
    }
}

// MARK: UITextFieldDelegate

extension SwapTokenSelectViewController: UITextFieldDelegate {
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }
}

// MARK: KeyboardAdoptable

extension SwapTokenSelectViewController: KeyboardAdoptable {
    func updateWhileKeyboardFrameChanging(_ frame: CGRect) {
        let tableView = rootView.tableView
        let keyboardFrame = rootView.convert(frame, from: nil)
        let overlap = max(rootView.bounds.maxY - keyboardFrame.minY - rootView.safeAreaInsets.bottom, 0)

        tableView.contentInset.bottom = overlap
        tableView.verticalScrollIndicatorInsets.bottom = overlap
    }
}

// MARK: EmptyStateViewOwnerProtocol

extension SwapTokenSelectViewController: EmptyStateViewOwnerProtocol {
    var emptyStateDelegate: EmptyStateDelegate { self }
    var emptyStateDataSource: EmptyStateDataSource { self }
    var contentViewForEmptyState: UIView { rootView.emptyStateContainer }
}

// MARK: EmptyStateDataSource

extension SwapTokenSelectViewController: EmptyStateDataSource {
    var viewForEmptyState: UIView? {
        let emptyView = EmptyStateView()
        emptyView.image = R.image.iconEmptyList()
        emptyView.title = emptyStateText
        emptyView.titleColor = R.color.colorTextSecondary()!
        emptyView.titleFont = .regularFootnote
        emptyView.verticalSpacing = rootView.emptyStateSpacing
        return emptyView
    }
}

// MARK: EmptyStateDelegate

extension SwapTokenSelectViewController: EmptyStateDelegate {
    var shouldDisplayEmptyState: Bool {
        emptyStateText != nil
    }
}

// MARK: Localizable

extension SwapTokenSelectViewController: Localizable {
    func applyLocalization() {
        if isViewLoaded {
            setupLocalization()
        }
    }
}

// MARK: Signatures

private extension SwapTokenSelectSectionViewModel {
    static var loadingPlaceholder: SwapTokenSelectSectionViewModel {
        SwapTokenSelectSectionViewModel(
            title: "",
            rows: Array(repeating: .loading, count: SwapTokenSelectViewController.Constants.loadingRowsCount)
        )
    }

    var isRetry: Bool {
        guard case .retry = rows.first else { return false }
        return true
    }

    var signature: [String] {
        [title] + rows.map { row in
            switch row {
            case let .token(viewModel):
                [
                    viewModel.chainAssetId.stringValue,
                    viewModel.balance?.amount ?? "",
                    viewModel.balance?.price ?? "",
                    viewModel.addAccountTitle ?? "",
                    String(viewModel.isCurrent),
                    String(viewModel.isPending)
                ].joined(with: .slash)
            case let .retry(viewModel):
                viewModel.title
            case .loading:
                "loading"
            }
        }
    }
}

private extension SwapTokenSelectChipViewModel {
    var signature: String {
        [String(describing: kind), title, String(isSelected)].joined(with: .slash)
    }
}

private extension SwapTokenSelectViewController {
    enum Constants {
        static let loadingRowsCount = 6
    }
}
