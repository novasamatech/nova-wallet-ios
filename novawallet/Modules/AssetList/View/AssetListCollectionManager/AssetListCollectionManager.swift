import UIKit

final class AssetListCollectionManager {
    weak var delegate: AssetListCollectionManagerDelegate?

    var collectionViewLayout: AssetListFlowLayout? {
        viewController?.rootView.collectionViewLayout
    }

    weak var viewController: AssetListViewController?

    private var groupsViewModel: AssetListViewModel
    private var activeBatchUpdates = 0
    private var needsReloadAfterBatchUpdates = false

    private let collectionViewDataSource: AssetListCollectionViewDataSource
    // swiftlint:disable:next weak_delegate
    private let collectionViewDelegate: AssetListCollectionViewDelegate

    init(
        viewController: AssetListViewController,
        bannersViewProvider: BannersViewProviderProtocol,
        alertViewModel: InlinableAlertView.Model? = nil,
        groupsViewModel: AssetListViewModel,
        delegate: AssetListCollectionManagerDelegate? = nil,
        selectedLocale: Locale
    ) {
        self.groupsViewModel = groupsViewModel
        self.viewController = viewController
        self.delegate = delegate

        collectionViewDataSource = AssetListCollectionViewDataSource(
            view: viewController,
            bannersViewProvider: bannersViewProvider,
            alertViewModel: alertViewModel,
            groupsViewModel: groupsViewModel,
            selectedLocale: selectedLocale
        )

        collectionViewDelegate = AssetListCollectionViewDelegate(
            bannersViewProvider: bannersViewProvider,
            groupsViewModel: groupsViewModel
        )

        setup()
    }

    private func setup() {
        collectionViewDataSource.groupsLayoutDelegate = self
        collectionViewDataSource.actionsDelegate = delegate
        collectionViewDelegate.selectionDelegate = self
        collectionViewDelegate.groupsLayoutDelegate = self

        viewController?.rootView.collectionView.dataSource = collectionViewDataSource
        viewController?.rootView.collectionView.delegate = collectionViewDelegate

        viewController?.rootView.collectionView.refreshControl?.addTarget(
            self,
            action: #selector(actionRefresh),
            for: .valueChanged
        )
    }

    @objc private func actionRefresh() {
        delegate?.actionRefresh()
    }

    private func updateLoadingState(for cell: UICollectionViewCell) {
        (cell as? AnimationUpdatibleView)?.updateLayerAnimationIfActive()
    }

    private func performBatchUpdates(
        _ updates: @escaping (UICollectionView) -> Void,
        completion: (() -> Void)? = nil
    ) {
        guard let collectionView = viewController?.rootView.collectionView else { return }

        activeBatchUpdates += 1
        collectionView.performBatchUpdates {
            updates(collectionView)
        } completion: { [weak self] _ in
            completion?()

            guard let self else { return }

            activeBatchUpdates -= 1

            if activeBatchUpdates == 0, needsReloadAfterBatchUpdates {
                reloadData()
            }
        }
    }

    func prepareForLayoutTransition() {
        collectionViewLayout?.animatingTransition = true
    }

    func endLayoutTransition() {
        collectionViewLayout?.animatingTransition = false
    }

    private func replaceViewModel(_ newViewModel: AssetListViewModel) {
        groupsViewModel = newViewModel

        collectionViewDataSource.groupsViewModel = newViewModel
        collectionViewDelegate.groupsViewModel = newViewModel
    }
}

// MARK: AssetListCollectionManagerPtotocol

extension AssetListCollectionManager: AssetListCollectionManagerProtocol {
    func setupCollectionView() {
        viewController?.rootView.collectionView.registerCellClass(EmptyCollectionCell.self)
        viewController?.rootView.collectionView.registerCellClass(InlinableAlertCollectionViewCell.self)
        viewController?.rootView.collectionView.registerCellClass(AssetListTokenGroupAssetCell.self)
        viewController?.rootView.collectionView.registerCellClass(AssetListNetworkGroupAssetCell.self)
        viewController?.rootView.collectionView.registerCellClass(AssetListTotalBalanceCell.self)
        viewController?.rootView.collectionView.registerCellClass(AssetListAccountCell.self)
        viewController?.rootView.collectionView.registerCellClass(AssetListSettingsCell.self)
        viewController?.rootView.collectionView.registerCellClass(AssetListLoadingCell.self)
        viewController?.rootView.collectionView.registerCellClass(AssetListEmptyCell.self)
        viewController?.rootView.collectionView.registerCellClass(AssetListRevealCell.self)
        viewController?.rootView.collectionView.registerCellClass(AssetListNftsCell.self)
        viewController?.rootView.collectionView.registerCellClass(AssetListMultisigOperationsCell.self)
        viewController?.rootView.collectionView.registerCellClass(BannersContainerCollectionViewCell.self)
        viewController?.rootView.collectionView.registerClass(
            AssetListNetworkView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader
        )

        collectionViewLayout?.register(
            AssetListOrganizerDecorationView.self,
            forDecorationViewOfKind: AssetListFlowLayout.DecorationIdentifiers.organizer
        )

        collectionViewLayout?.register(
            AssetListNetworkGroupDecorationView.self,
            forDecorationViewOfKind: AssetListFlowLayout.DecorationIdentifiers.networkGroup
        )

        collectionViewLayout?.register(
            AssetListTokenGroupDecorationView.self,
            forDecorationViewOfKind: AssetListFlowLayout.DecorationIdentifiers.tokenGroup
        )
    }

    func reloadData() {
        needsReloadAfterBatchUpdates = activeBatchUpdates > 0
        viewController?.rootView.collectionView.reloadData()
    }

    func reloadSection(_ section: Int) {
        performBatchUpdates { $0.reloadSections([section]) }
    }

    func changeCollectionViewLayout(
        from _: AssetListViewModel,
        to newViewModel: AssetListViewModel
    ) {
        guard let view = viewController?.rootView else { return }

        prepareForLayoutTransition()
        updateTokensGroupLayout()

        view.collectionViewLayout.changeGroupLayoutStyle(to: newViewModel.listGroupStyle)

        let removingIndexes = (0 ..< view.collectionView.numberOfSections).filter { section in
            section >= AssetListFlowLayout.SectionType.assetsStartingSection
        }

        let insertingSectionsCount = newViewModel.displayedGroups.count
            + AssetListFlowLayout.SectionType.trailingSectionsCount

        let insertingIndexes = (0 ..< insertingSectionsCount).map { index in
            AssetListFlowLayout.SectionType.assetsStartingSection + index
        }

        replaceViewModel(newViewModel)

        performBatchUpdates { collectionView in
            collectionView.deleteSections(IndexSet(removingIndexes))
            collectionView.insertSections(IndexSet(insertingIndexes))
        } completion: { [weak self] in
            self?.endLayoutTransition()
        }
    }

    func updateTokensGroupLayout() {
        guard
            let collectionViewLayout,
            groupsViewModel.listGroupStyle == .tokens
        else {
            return
        }

        groupsViewModel.displayedGroups.enumerated().forEach { groupIndex, group in
            guard case let .token(groupViewModel) = group else {
                return
            }

            let sectionIndex = collectionViewLayout.assetSectionIndex(from: groupIndex)

            collectionViewLayout.changeSection(
                byChanging: sectionIndex,
                for: groupViewModel.token.symbol
            )

            collectionViewLayout.setExpandableSection(
                for: groupViewModel.token.symbol,
                groupViewModel.assets.count > 1
            )
        }
    }

    func updateAlertViewModel(with model: InlinableAlertView.Model?) {
        collectionViewDataSource.alertViewModel = model
    }

    func updateGroupsViewModel(with model: AssetListViewModel) {
        replaceViewModel(model)
    }

    func updateHeaderViewModel(with model: AssetListHeaderViewModel?) {
        collectionViewDataSource.headerViewModel = model
    }

    func updateOrganizerViewModel(with model: AssetListOrganizerViewModel?) {
        collectionViewDataSource.organizerViewModel = model
    }

    func updateBanners(available: Bool) {
        collectionViewDataSource.bannersAvailable = available
    }

    func updateSelectedLocale(with locale: Locale) {
        collectionViewDataSource.selectedLocale = locale
    }

    func updateLoadingState() {
        viewController?.rootView.collectionView.visibleCells.forEach { updateLoadingState(for: $0) }
    }
}

// MARK: AssetListCollectionViewLayoutDelegate

extension AssetListCollectionManager: AssetListCollectionViewLayoutDelegate {
    func sectionInsets(for type: AssetListFlowLayout.SectionType, section: Int) -> UIEdgeInsets {
        viewController?.rootView.collectionViewLayout.sectionInsets(
            for: type,
            section: section
        ) ?? .zero
    }

    func groupExpandable(for symbol: String) -> Bool {
        collectionViewLayout?.state(for: symbol)?.expandable ?? false
    }

    func expandAssetGroup(for symbol: String, in section: Int) {
        collectionViewLayout?.expandAssetGroup(for: symbol)
        reloadSection(section)
    }

    func collapseAssetGroup(for symbol: String, in section: Int) {
        collectionViewLayout?.collapseAssetGroup(for: symbol)
        reloadSection(section)
    }

    func cellHeight(for type: AssetListFlowLayout.CellType, at indexPath: IndexPath) -> CGFloat {
        viewController?.rootView.collectionViewLayout.cellHeight(
            for: type,
            at: indexPath
        ) ?? .zero
    }

    func groupExpanded(for symbol: String) -> Bool {
        collectionViewLayout?.expanded(for: symbol) ?? false
    }
}

// MARK: AssetListCollectionSelectionDelegate

extension AssetListCollectionManager: AssetListCollectionSelectionDelegate {
    func selectOrganizerItem(at index: Int) {
        delegate?.selectOrganizerItem(at: index)
    }

    func selectAsset(for chainAssetId: ChainAssetId) {
        delegate?.selectAsset(for: chainAssetId)
    }

    func selectTokensReveal() {
        delegate?.actionManage()
    }
}
