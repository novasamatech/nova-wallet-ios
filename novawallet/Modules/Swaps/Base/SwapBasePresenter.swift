import Foundation

class SwapBasePresenter {
    let logger: LoggerProtocol
    let selectedWallet: MetaAccountModel
    let dataValidatingFactory: SwapDataValidatorFactoryProtocol
    let priceDiffFactory: SwapPriceDifferenceModelFactoryProtocol
    let priceStore: AssetExchangePriceStoring

    private(set) var balances: [ChainAssetId: AssetBalance] = [:]
    private(set) var accountInfoDict: [ChainModel.Id: AccountInfo] = [:]
    var collateralLimits: [ChainAssetId: HydraAave.CollateralLimit] = [:]

    var payAssetBalance: AssetBalance? {
        getPayChainAsset().flatMap { balances[$0.chainAssetId] }
    }

    var payAssetCollateralLimit: HydraAave.CollateralLimit? {
        getPayChainAsset().flatMap { collateralLimits[$0.chainAssetId] }
    }

    var isPayAssetCollateralLimitPending: Bool {
        getPayChainAsset().map { $0.mayBackHydraAaveLoan && collateralLimits[$0.chainAssetId] == nil } ?? false
    }

    var feeAssetBalance: AssetBalance? {
        getFeeChainAsset().flatMap { balances[$0.chainAssetId] }
    }

    var receiveAssetBalance: AssetBalance? {
        getReceiveChainAsset().flatMap { balances[$0.chainAssetId] }
    }

    var utilityAssetBalance: AssetBalance? {
        guard let utilityAssetId = getFeeChainAsset()?.chain.utilityChainAssetId() else {
            return nil
        }

        return balances[utilityAssetId]
    }

    var payAssetPriceData: PriceData? {
        getPayChainAsset().flatMap { priceStore.displayPrice(for: $0.chainAssetId) }
    }

    var receiveAssetPriceData: PriceData? {
        getReceiveChainAsset().flatMap { priceStore.displayPrice(for: $0.chainAssetId) }
    }

    func networkFeeViewModel(
        using factory: SwapBaseViewModelFactoryProtocol,
        locale: Locale
    ) -> LoadableViewModelState<NetworkFeeInfoViewModel> {
        guard let operations = quote?.metaOperations, let fee else { return .loading }

        let total = fee.displayTotal(matching: operations, priceStore: priceStore)
        return .loaded(value: factory.feeViewModel(total: total, locale: locale))
    }

    var assetBalanceExistences: [ChainAssetId: AssetBalanceExistence] = [:]

    var payAssetBalanceExistense: AssetBalanceExistence? {
        getPayChainAsset().flatMap { assetBalanceExistences[$0.chainAssetId] }
    }

    var receiveAssetBalanceExistense: AssetBalanceExistence? {
        getReceiveChainAsset().flatMap { assetBalanceExistences[$0.chainAssetId] }
    }

    var feeAssetBalanceExistense: AssetBalanceExistence? {
        getFeeChainAsset().flatMap { assetBalanceExistences[$0.chainAssetId] }
    }

    var utilityAssetBalanceExistense: AssetBalanceExistence? {
        getFeeChainAsset()?.chain.utilityChainAsset().flatMap {
            assetBalanceExistences[$0.chainAssetId]
        }
    }

    var destUtilityAssetBalanceExistense: AssetBalanceExistence? {
        getReceiveChainAsset()?.chain.utilityChainAsset().flatMap {
            assetBalanceExistences[$0.chainAssetId]
        }
    }

    private var validationId: UUID?

    var fee: AssetExchangeFee?
    var maxAmountFeeModel: AssetExchangeFee?
    var quoteResult: Result<AssetExchangeQuote, Error>?

    var quote: AssetExchangeQuote? {
        switch quoteResult {
        case let .success(quote):
            return quote
        case .failure, .none:
            return nil
        }
    }

    var resolvedCommission: AssetExchangeCommission? {
        quote?.commission
    }

    var chargesCommission: Bool {
        resolvedCommission != nil
    }

    var netAmountOut: Balance {
        quote?.netReceiveEstimate ?? 0
    }

    var grossAmountOut: Balance {
        quote?.route.amountOut ?? 0
    }

    var originAccountInfo: AccountInfo? {
        getFeeChainAsset()?.chain.utilityChainAsset().flatMap {
            accountInfoDict[$0.chain.chainId]
        }
    }

    var destAccountInfo: AccountInfo? {
        getReceiveChainAsset()?.chain.utilityChainAsset().flatMap {
            accountInfoDict[$0.chain.chainId]
        }
    }

    init(
        selectedWallet: MetaAccountModel,
        dataValidatingFactory: SwapDataValidatorFactoryProtocol,
        priceDiffFactory: SwapPriceDifferenceModelFactoryProtocol,
        priceStore: AssetExchangePriceStoring,
        logger: LoggerProtocol
    ) {
        self.selectedWallet = selectedWallet
        self.dataValidatingFactory = dataValidatingFactory
        self.priceDiffFactory = priceDiffFactory
        self.priceStore = priceStore
        self.logger = logger
    }

    func getSwapModel() -> SwapModel? {
        guard
            let payChainAsset = getPayChainAsset(),
            let receiveChainAsset = getReceiveChainAsset(),
            let feeChainAsset = getFeeChainAsset(),
            let quoteArgs = getQuoteArgs() else {
            return nil
        }

        return .init(
            payChainAsset: payChainAsset,
            receiveChainAsset: receiveChainAsset,
            feeChainAsset: feeChainAsset,
            spendingAmount: getSpendingInputAmount(),
            payAssetBalance: payAssetBalance,
            feeAssetBalance: feeAssetBalance,
            receiveAssetBalance: receiveAssetBalance,
            utilityAssetBalance: utilityAssetBalance,
            payAssetExistense: payAssetBalanceExistense,
            receiveAssetExistense: receiveAssetBalanceExistense,
            feeAssetExistense: feeAssetBalanceExistense,
            utilityAssetExistense: utilityAssetBalanceExistense,
            feeModel: fee,
            quoteArgs: quoteArgs,
            quote: quote,
            slippage: getSlippage(),
            accountInfo: originAccountInfo,
            destAccountInfo: destAccountInfo,
            destUtilityAssetExistence: destUtilityAssetBalanceExistense,
            payAssetCollateralLimit: payAssetCollateralLimit,
            maxAmountFeeModel: getMaxAmountFeeModel()
        )
    }

    func getMaxModel() -> SwapMaxModel {
        getMaxModel(feeModel: fee)
    }

    func getMaxModel(feeModel: AssetExchangeFee?) -> SwapMaxModel {
        .init(
            payChainAsset: getPayChainAsset(),
            feeChainAsset: getFeeChainAsset(),
            receiveChainAsset: getReceiveChainAsset(),
            balance: payAssetBalance,
            feeModel: feeModel,
            quote: quote,
            payAssetExistense: payAssetBalanceExistense,
            receiveAssetExistense: receiveAssetBalanceExistense,
            accountInfo: originAccountInfo,
            payAssetCollateralLimit: payAssetCollateralLimit
        )
    }

    func getPriceDifferenceModel() -> SwapDifferenceModel? {
        guard
            let quote,
            let assetInfoIn = getPayChainAsset()?.assetDisplayInfo,
            let assetInfoOut = getReceiveChainAsset()?.assetDisplayInfo else {
            return nil
        }

        let params = RateParams(
            assetDisplayInfoIn: assetInfoIn,
            assetDisplayInfoOut: assetInfoOut,
            amountIn: quote.route.amountIn,
            amountOut: grossAmountOut
        )

        return priceDiffFactory.createModel(
            params: params,
            priceIn: payAssetPriceData,
            priceOut: receiveAssetPriceData
        )
    }

    func getSpendingInputAmount() -> Decimal? {
        fatalError("Must be implemented by parent class")
    }

    func getMaxAmountFeeModel() -> AssetExchangeFee? {
        maxAmountFeeModel
    }

    func getQuoteArgs() -> AssetConversion.QuoteArgs? {
        fatalError("Must be implemented by parent class")
    }

    func getSlippage() -> BigRational {
        fatalError("Must be implemented by parent class")
    }

    func getPayChainAsset() -> ChainAsset? {
        fatalError("Must be implemented by parent class")
    }

    func getReceiveChainAsset() -> ChainAsset? {
        fatalError("Must be implemented by parent class")
    }

    func getFeeChainAsset() -> ChainAsset? {
        fatalError("Must be implemented by parent class")
    }

    func shouldHandleRoute(for _: AssetConversion.QuoteArgs?) -> Bool {
        fatalError("Must be implemented by parent class")
    }

    func estimateFee() {
        fatalError("Must be implemented by parent class")
    }

    func applySwapMax() {
        fatalError("Must be implemented by parent class")
    }

    func applyPoolTradeLimit(amount _: Balance, direction _: AssetConversion.Direction) {
        fatalError("Must be implemented by parent class")
    }

    func canApplyPoolTradeLimit() -> Bool {
        false
    }

    func resetPoolTradeLimitCorrection() {}

    func handleBaseError(_: SwapBaseError) {}

    func handleNewQuote(_: AssetExchangeQuote, for _: AssetConversion.QuoteArgs) {}

    func handleNewFee(
        _: AssetExchangeFee?,
        feeChainAssetId _: ChainAssetId?
    ) {}

    func handleUnchangedFee(_: AssetExchangeFee, feeChainAssetId _: ChainAssetId?) {}

    func handleNewBalance(_: AssetBalance?, for _: ChainAssetId) {}

    func handleNewBalanceExistense(_: AssetBalanceExistence, chainAssetId _: ChainAssetId) {}

    func handleNewAccountInfo(_: AccountInfo?, chainId _: ChainModel.Id) {}

    func handleNewCollateralLimit(for _: ChainAssetId) {}

    func canAdoptRequote(_: Result<AssetExchangeQuote, Error>) -> Bool {
        true
    }

    func handleFailedAsyncValidation() {}

    func getExchangerConfirmValidations(for _: SwapModel, locale _: Locale) -> [DataValidating] {
        []
    }

    func handleExchangerRouteChange(
        _ result: Result<AssetExchangeQuote, Error>,
        for quoteArgs: AssetConversion.QuoteArgs
    ) {
        switch result {
        case let .success(quote):
            didReceive(quote: quote, for: quoteArgs)
        case let .failure(error):
            didReceive(baseError: .quote(error, quoteArgs))
        }
    }

    func handleBaseError(
        _ error: SwapBaseError,
        view: ControllerBackedProtocol?,
        interactor: SwapBaseInteractorInputProtocol,
        wireframe: SwapBaseWireframeProtocol,
        locale: Locale
    ) {
        logger.error("Did receive base error: \(error)")

        switch error {
        case let .quote(error, args):
            guard shouldHandleRoute(for: args), canAdoptRequote(.failure(error)) else {
                return
            }

            quoteResult = .failure(error)
        case .fetchFeeFailed:
            wireframe.presentRequestStatus(on: view, locale: locale) { [weak self] in
                self?.estimateFee()
            }
        case let .assetBalanceExistence(_, chainAsset):
            wireframe.presentRequestStatus(on: view, locale: locale) {
                interactor.retryAssetBalanceExistenseFetch(for: chainAsset)
            }
        case let .collateralLimit(_, chainAssetId):
            if collateralLimits[chainAssetId] == nil {
                didReceive(collateralLimit: .unrestricted, for: chainAssetId)
            }
        }
    }
}

extension SwapBasePresenter {
    @discardableResult
    func invalidateValidation() -> Bool {
        let wasValidating = validationId != nil
        validationId = nil
        return wasValidating
    }

    private func duringValidation<Value>(_ action: @escaping (Value) -> Void) -> (Value) -> Void {
        { [weak self, validationId] value in
            guard let validationId, self?.validationId == validationId else {
                return
            }

            action(value)
        }
    }

    func runValidation(
        interactor: SwapBaseInteractorInputProtocol,
        locale: Locale,
        notifyingOnSuccess success: @escaping (SwapModel) -> Void,
        notifyingOnStop stop: @escaping DataValidationRunnerStopClosure,
        notifyingOnResume resume: @escaping DataValidationRunnerResumeClosure
    ) {
        guard let swapModel = getSwapModel() else {
            return
        }

        let id = UUID()
        validationId = id

        let validators = getBaseValidations(for: swapModel, interactor: interactor, locale: locale)

        DataValidationRunner(validators: validators).runValidation(
            notifyingOnSuccess: { [weak self] in
                guard let self, validationId == id else {
                    return
                }

                invalidateValidation()
                success(swapModel)
            },
            notifyingOnStop: duringValidation(stop),
            notifyingOnResume: duringValidation(resume)
        )
    }

    private func getIntermediateEdValidation(
        for swapModel: SwapModel,
        interactor: SwapBaseInteractorInputProtocol,
        locale: Locale
    ) -> DataValidating? {
        // for last operation validation is covered by canReceive
        if let quote = swapModel.quote, quote.metaOperations.count > 1 {
            return dataValidatingFactory.passesIntermediateEDValidation(
                params: swapModel,
                remoteValidatingClosure: { [weak self, validationId] closureParams in
                    guard let self, let validationId, self.validationId == validationId else {
                        return
                    }

                    interactor.requestValidatingIntermediateED(
                        for: closureParams.operations.dropLast(),
                        netFlow: quote.commissionNetFlow(),
                        slippage: swapModel.slippage,
                        direction: swapModel.quoteArgs.direction,
                        completion: duringValidation(notifyingFailedCheck(closureParams.completionClosure))
                    )
                },
                locale: locale
            )
        } else {
            return nil
        }
    }

    private func getQuoteValidation(
        for swapModel: SwapModel,
        interactor: SwapBaseInteractorInputProtocol,
        locale: Locale
    ) -> DataValidating {
        let scope = AssetExchangeQuoteScope.requoting(swapModel.quote)

        return dataValidatingFactory.passesRealtimeQuoteValidation(
            params: swapModel,
            remoteValidatingClosure: { [weak self, validationId] args, completion in
                guard let self, let validationId, self.validationId == validationId else {
                    return
                }

                interactor.requestValidatingQuote(
                    for: args,
                    scope: scope,
                    completion: duringValidation(completion)
                )
            },
            onQuoteUpdate: duringValidation { [weak self] quote in
                self?.quoteResult = .success(quote)
                self?.handleNewQuote(quote, for: swapModel.quoteArgs)
            },
            onInvalidQuote: duringValidation { [weak self] reason in
                guard case let .routeChanged(result) = reason else {
                    self?.handleFailedAsyncValidation()
                    return
                }

                self?.handleExchangerRouteChange(result, for: swapModel.quoteArgs)
            },
            locale: locale
        )
    }

    private func getPoolTradeLimitValidation(
        for swapModel: SwapModel,
        interactor: SwapBaseInteractorInputProtocol,
        locale: Locale
    ) -> DataValidating {
        let isValidationCurrent = { [weak self, validationId] in
            validationId != nil && self?.validationId == validationId
        }

        return dataValidatingFactory.noPoolTradeLimitExceeded(
            params: swapModel,
            isValidationCurrent: isValidationCurrent,
            remoteValidatingClosure: { [weak self] route, completion in
                guard isValidationCurrent() else {
                    return
                }

                interactor.requestValidatingPoolTradeLimits(for: route, slippage: swapModel.slippage) { check in
                    guard isValidationCurrent() else {
                        return
                    }

                    if case .withinLimits = check {
                        self?.resetPoolTradeLimitCorrection()
                    } else {
                        self?.handleFailedAsyncValidation()
                    }

                    completion(check)
                }
            },
            poolTradeLimitAction: canApplyPoolTradeLimit()
                ? { [weak self] amount, direction in
                    guard isValidationCurrent() else {
                        return
                    }

                    self?.applyPoolTradeLimit(amount: amount, direction: direction)
                }
                : nil,
            locale: locale
        )
    }

    private func getBaseValidations(
        for swapModel: SwapModel,
        interactor: SwapBaseInteractorInputProtocol,
        locale: Locale
    ) -> [DataValidating] {
        var baseValidations = [
            dataValidatingFactory.has(
                fee: swapModel.feeModel?.originExtrinsicFee(),
                locale: locale
            ) { [weak self] in
                self?.estimateFee()
            },
            dataValidatingFactory.hasSufficientBalance(
                params: swapModel,
                swapMaxAction: { [weak self] in
                    self?.applySwapMax()
                },
                locale: locale
            ),
            dataValidatingFactory.notViolatingMinBalancePaying(
                fee: swapModel.feeChainAsset.isUtilityAsset ? swapModel.feeModel?.originExtrinsicFee() : nil,
                total: swapModel.utilityAssetBalance?.balanceCountingEd,
                minBalance: swapModel.feeChainAsset.isUtilityAsset ? swapModel.utilityAssetExistense?.minBalance : 0,
                asset: swapModel.utilityChainAsset?.assetDisplayInfo ?? swapModel.feeChainAsset.assetDisplayInfo,
                locale: locale
            ),
            dataValidatingFactory.canReceive(params: swapModel, locale: locale),
            dataValidatingFactory.noDustRemains(
                params: swapModel,
                swapMaxAction: { [weak self] in
                    self?.applySwapMax()
                },
                locale: locale
            )
        ]

        baseValidations.append(
            getPoolTradeLimitValidation(for: swapModel, interactor: interactor, locale: locale)
        )

        // for last operation validation is covered by canReceive
        if let edValidation = getIntermediateEdValidation(for: swapModel, interactor: interactor, locale: locale) {
            baseValidations.append(edValidation)
        }

        let quoteValidation = getQuoteValidation(for: swapModel, interactor: interactor, locale: locale)

        if swapModel.quote?.hasExchangeOperation == true {
            return baseValidations + getExchangerConfirmValidations(for: swapModel, locale: locale) + [quoteValidation]
        }

        baseValidations.append(quoteValidation)

        // need to use recent quote as quote validation might change the price diff
        let highPriceDiffValidation = dataValidatingFactory.noHighPriceDifference(
            paramsClosure: { [weak self] in
                self?.getPriceDifferenceModel()
            },
            locale: locale
        )

        baseValidations.append(highPriceDiffValidation)

        return baseValidations
    }
}

extension SwapBasePresenter: SwapBaseInteractorOutputProtocol {
    func didReceive(quote: AssetExchangeQuote, for quoteArgs: AssetConversion.QuoteArgs) {
        guard shouldHandleRoute(for: quoteArgs), canAdoptRequote(.success(quote)) else {
            return
        }

        logger.debug("New quote: \(quote)")

        quoteResult = .success(quote)

        handleNewQuote(quote, for: quoteArgs)
    }

    func didReceive(fee: AssetExchangeFee, feeChainAssetId: ChainAssetId?) {
        guard self.fee != fee else {
            handleUnchangedFee(fee, feeChainAssetId: feeChainAssetId)
            return
        }

        logger.debug("Did receive new fee: \(fee)")

        self.fee = fee

        handleNewFee(fee, feeChainAssetId: feeChainAssetId)
    }

    func didReceive(baseError: SwapBaseError) {
        logger.error("Did receive error: \(baseError)")

        handleBaseError(baseError)
    }

    func didReceive(balance: AssetBalance?, for chainAsset: ChainAssetId) {
        guard balances[chainAsset] != balance else {
            return
        }

        logger.debug("New balance: \(String(describing: balance))")

        balances[chainAsset] = balance

        handleNewBalance(balance, for: chainAsset)
    }

    func didReceiveAssetBalance(existense: AssetBalanceExistence, chainAssetId: ChainAssetId) {
        guard assetBalanceExistences[chainAssetId] != existense else {
            return
        }

        logger.debug("New balance existence: \(existense)")

        assetBalanceExistences[chainAssetId] = existense

        handleNewBalanceExistense(existense, chainAssetId: chainAssetId)
    }

    func didReceive(accountInfo: AccountInfo?, chainId: ChainModel.Id) {
        guard accountInfoDict[chainId] != accountInfo else {
            return
        }

        logger.debug("New account info \(chainId): \(String(describing: accountInfo))")

        accountInfoDict[chainId] = accountInfo

        handleNewAccountInfo(accountInfo, chainId: chainId)
    }

    func didReceive(collateralLimit: HydraAave.CollateralLimit, for chainAssetId: ChainAssetId) {
        guard collateralLimits[chainAssetId] != collateralLimit else {
            return
        }

        logger.debug("New collateral limit \(chainAssetId): \(collateralLimit)")

        collateralLimits[chainAssetId] = collateralLimit

        handleNewCollateralLimit(for: chainAssetId)
    }
}

private extension SwapBasePresenter {
    func notifyingFailedCheck(_ completion: @escaping SwapInterEDCheckClosure) -> SwapInterEDCheckClosure {
        { [weak self] result in
            if result != nil {
                self?.handleFailedAsyncValidation()
            }

            completion(result)
        }
    }
}
