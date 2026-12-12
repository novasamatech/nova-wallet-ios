import Foundation
import BigInt
import Foundation_iOS
import Operation_iOS

final class AssetDetailsPresenter: RampFlowManaging, AssetPriceChartInputOwnerProtocol {
    weak var view: AssetDetailsViewProtocol?
    weak var assetPriceChartModule: AssetPriceChartModuleInputProtocol?

    let wireframe: AssetDetailsWireframeProtocol
    let ahmViewModelFactory: AHMInfoViewModelFactoryProtocol
    let viewModelFactory: AssetDetailsViewModelFactoryProtocol
    let interactor: AssetDetailsInteractorInputProtocol
    let chainAsset: ChainAsset
    let selectedAccount: MetaAccountModel
    let logger: LoggerProtocol?

    private var ahmInfo: AHMFullInfo?
    private var priceData: PriceData?
    private var balance: AssetBalance?
    private var locks: [AssetLock] = []
    private var holds: [AssetHold] = []
    private var externalAssetBalances: [ExternalAssetBalance] = []
    private var rampActions: [RampAction] = []
    private var availableOperations: AssetDetailsOperation = []
    private var swapAvailability: AssetDetailsSwapAvailability = .unavailable

    init(
        interactor: AssetDetailsInteractorInputProtocol,
        localizableManager: LocalizationManagerProtocol,
        chainAsset: ChainAsset,
        selectedAccount: MetaAccountModel,
        ahmViewModelFactory: AHMInfoViewModelFactoryProtocol,
        viewModelFactory: AssetDetailsViewModelFactoryProtocol,
        wireframe: AssetDetailsWireframeProtocol,
        logger: LoggerProtocol?
    ) {
        self.interactor = interactor
        self.wireframe = wireframe
        self.chainAsset = chainAsset
        self.selectedAccount = selectedAccount
        self.ahmViewModelFactory = ahmViewModelFactory
        self.viewModelFactory = viewModelFactory
        self.logger = logger
        localizationManager = localizableManager
    }
}

// MARK: Private

private extension AssetDetailsPresenter {
    func calculateTotalExternalBalances(for externalBalances: [ExternalAssetBalance]) -> BigUInt {
        externalBalances.reduce(0) { $0 + $1.amount }
    }

    func updateView() {
        guard let view, let balance else {
            return
        }

        let assetDetailsModel = viewModelFactory.createAssetDetailsModel(chainAsset: chainAsset)
        view.didReceive(assetModel: assetDetailsModel)

        let totalExternalBalances = calculateTotalExternalBalances(for: externalAssetBalances)

        let balanceModel = viewModelFactory.createBalanceViewModel(
            params: .init(
                chain: chainAsset.chain,
                total: balance.totalInPlank + totalExternalBalances,
                locked: balance.locked + totalExternalBalances,
                transferrable: balance.transferable,
                externalBalances: externalAssetBalances,
                assetDisplayInfo: chainAsset.assetDisplayInfo,
                priceData: priceData,
                locale: selectedLocale
            )
        )

        view.didReceive(balance: balanceModel)
        view.didReceive(availableOperations: availableOperations)
        view.didReceive(swapUnavailableReason: createSwapUnavailableReason())

        let ahmAlertModel: InlinableAlertView.Model? = if let ahmInfo {
            ahmViewModelFactory.createAssetDetailsAlertViewModel(
                info: ahmInfo,
                locale: selectedLocale
            )
        } else {
            nil
        }

        view.didReceive(ahmAlert: ahmAlertModel)
    }

    func createSwapUnavailableReason() -> String? {
        guard swapAvailability == .regionRefused else {
            return nil
        }

        return R.string(preferredLanguages: selectedLocale.rLanguages).localizable.swapsExchangerRegionUnavailable()
    }

    func validateAndProccedRamp(with type: RampActionType) {
        wireframe.checkingSupport(
            of: .ramp(
                type: type,
                chainAsset: chainAsset,
                all: rampActions
            ),
            for: selectedAccount,
            sheetPresentingView: view
        ) { [weak self] in
            guard let self else { return }

            startRampFlow(
                from: view,
                actions: rampActions,
                rampType: type,
                wireframe: wireframe,
                chainAsset: chainAsset,
                locale: selectedLocale
            )
        }
    }

    func showReceiveTokens() {
        guard let view = view,
              let metaChainAccountResponse = selectedAccount.fetchMetaChainAccount(
                  for: chainAsset.chain.accountRequest()
              ) else {
            return
        }

        wireframe.showReceiveTokens(
            from: view,
            chainAsset: chainAsset,
            metaChainAccountResponse: metaChainAccountResponse
        )
    }
}

// MARK: AssetDetailsPresenterProtocol

extension AssetDetailsPresenter: AssetDetailsPresenterProtocol {
    func setup() {
        interactor.setup()
        updateView()
    }

    func handleSend() {
        wireframe.showSendTokens(
            from: view,
            chainAsset: chainAsset
        )
    }

    func handleReceive() {
        switch selectedAccount.type {
        case .secrets, .paritySigner, .polkadotVault, .proxied, .multisig:
            showReceiveTokens()
        case .ledger, .genericLedger:
            if let assetRawType = chainAsset.asset.type, case .orml = AssetType(rawValue: assetRawType) {
                wireframe.showLedgerNotSupport(for: chainAsset.asset.symbol, from: view)
            } else {
                showReceiveTokens()
            }

        case .watchOnly:
            wireframe.showNoSigning(from: view)
        }
    }

    func handleBuySell() {
        let availableOptions: RampActionAvailabilityOptions = if availableOperations.buySellAvailable() {
            .init([.onRamp, .offRamp])
        } else if availableOperations.buyAvailable() {
            .init([.onRamp])
        } else if availableOperations.sellAvailable() {
            .init([.offRamp])
        } else {
            .init([])
        }

        wireframe.presentRampActionsSheet(
            from: view,
            availableOptions: availableOptions,
            delegate: self,
            locale: selectedLocale
        ) { [weak self] selectedAction in
            self?.validateAndProccedRamp(with: selectedAction)
        }
    }

    func handleLocks() {
        guard let balance = balance else {
            return
        }
        let precision = chainAsset.asset.precision

        let groupedExternalBalances = externalAssetBalances
            .groupByAssetType()
            .mapValues { $0.decimal(precision: precision) }

        let balanceContext = BalanceContext(
            free: balance.freeInPlank.decimal(precision: precision),
            reserved: balance.reservedInPlank.decimal(precision: precision),
            frozen: balance.frozenInPlank.decimal(precision: precision),
            external: groupedExternalBalances,
            price: priceData.map { Decimal(string: $0.price) ?? 0 } ?? 0,
            priceChange: priceData?.dayChange ?? 0,
            priceId: priceData?.currencyId,
            balanceLocks: locks,
            balanceHolds: holds
        )
        let model = AssetDetailsLocksViewModel(
            balanceContext: balanceContext,
            amountFormatter: viewModelFactory.amountFormatter(
                assetDisplayInfo: chainAsset.assetDisplayInfo,
                shouldDisplayFullInteger: false
            ),
            priceFormatter: viewModelFactory.priceFormatter(
                priceId: priceData?.currencyId,
                shouldDisplayFullInteger: false
            ),
            precision: Int16(precision)
        )
        wireframe.showLocks(from: view, model: model)
    }

    func handleSwap() {
        let initState = switch swapAvailability {
        case .receive:
            SwapSetupInitState(payChainAsset: nil, receiveChainAsset: chainAsset)
        case .pay, .unavailable, .regionRefused:
            SwapSetupInitState(payChainAsset: chainAsset)
        }

        wireframe.showSwaps(from: view, initState: initState)
    }

    func handleAHMAlertClose() {
        interactor.closeAHMAlert()
    }

    func handleAHMAlertAction() {
        guard
            let destinationChain = ahmInfo?.destinationChain,
            let asset = ahmInfo?.asset
        else { return }

        let chainAsset = ChainAsset(
            chain: destinationChain,
            asset: asset
        )

        wireframe.showAssetDetails(
            from: view,
            chainAsset: chainAsset
        )
    }

    func handleAHMAlertLearnMore() {
        guard
            let view,
            let ahmWikiUrl = ahmInfo?.info.wikiURL
        else { return }

        wireframe.showWeb(
            url: ahmWikiUrl,
            from: view,
            style: .automatic
        )
    }
}

// MARK: AssetDetailsInteractorOutputProtocol

extension AssetDetailsPresenter: AssetDetailsInteractorOutputProtocol {
    func didReceive(ahmInfo: AHMFullInfo?) {
        guard ahmInfo != self.ahmInfo else { return }

        self.ahmInfo = ahmInfo
        updateView()
    }

    func didReceive(rampActions: [RampAction]) {
        self.rampActions = rampActions
        updateView()
    }

    func didReceive(balance: AssetBalance?) {
        self.balance = balance
        updateView()
    }

    func didReceive(lockChanges: [DataProviderChange<AssetLock>]) {
        locks = locks.applying(changes: lockChanges)
        updateView()
    }

    func didReceive(holdsChanges: [DataProviderChange<AssetHold>]) {
        holds = holds.applying(changes: holdsChanges)
        updateView()
    }

    func didReceive(price: PriceData?) {
        priceData = price
        updateView()
    }

    func didReceive(selectedCurrency: Currency) {
        assetPriceChartModule?.updateSelectedCurrency(selectedCurrency)
    }

    func didReceive(availableOperations: AssetDetailsOperation) {
        self.availableOperations = availableOperations
        updateView()
    }

    func didReceive(swapAvailability: AssetDetailsSwapAvailability) {
        self.swapAvailability = swapAvailability
    }

    func didReceive(externalBalanceChanges: [DataProviderChange<ExternalAssetBalance>]) {
        externalAssetBalances = externalAssetBalances.applying(changes: externalBalanceChanges)
        updateView()
    }

    func didReceive(error: AssetDetailsError) {
        logger?.error("Did receive error: \(error)")
    }
}

// MARK: Localizable

extension AssetDetailsPresenter: Localizable {
    func applyLocalization() {
        if view?.isSetup == true {
            updateView()
            assetPriceChartModule?.updateLocale(selectedLocale)
        }
    }
}

// MARK: ModalPickerViewControllerDelegate

extension AssetDetailsPresenter: ModalPickerViewControllerDelegate {
    func modalPickerDidSelectModelAtIndex(_ index: Int, context: AnyObject?) {
        guard let modalPickerContext = context as? ModalPickerClosureContext else {
            return
        }

        modalPickerContext.process(selectedIndex: index)
    }
}

// MARK: RampDelegate

extension AssetDetailsPresenter: RampDelegate {
    func rampDidComplete(
        action: RampActionType,
        chainAsset _: ChainAsset
    ) {
        wireframe.dropModalFlow(from: view) { [weak self] in
            guard let self else { return }

            wireframe.presentRampDidComplete(
                view: view,
                action: action,
                locale: selectedLocale
            )
        }
    }
}

// MARK: AssetPriceChartModuleOutputProtocol

extension AssetDetailsPresenter: AssetPriceChartModuleOutputProtocol {
    func didReceiveChartState(_ state: AssetPriceChartState) {
        switch state {
        case .loading, .available:
            view?.didReceiveChartAvailable(true)
        case .unavailable:
            view?.didReceiveChartAvailable(false)
        }
    }
}
