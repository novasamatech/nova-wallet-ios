import Foundation
import BigInt
import Foundation_iOS

typealias SwapRemoteValidatingClosure = (AssetConversion.QuoteArgs, @escaping SwapModel.QuoteValidateClosure) -> Void

struct SwapInterEDValidatingParams {
    let operations: [AssetExchangeMetaOperationProtocol]
    let completionClosure: SwapInterEDCheckClosure
}

typealias SwapInterEDValidatingClosure = (SwapInterEDValidatingParams) -> Void

typealias SwapPoolTradeLimitApplying = (Balance, AssetConversion.Direction) -> Void

protocol SwapDataValidatorFactoryProtocol: BaseDataValidatingFactoryProtocol {
    func hasSufficientBalance(
        params: SwapModel,
        swapMaxAction: @escaping () -> Void,
        locale: Locale
    ) -> DataValidating

    func canReceive(params: SwapModel, locale: Locale) -> DataValidating

    func noDustRemains(
        params: SwapModel,
        swapMaxAction: @escaping () -> Void,
        locale: Locale
    ) -> DataValidating

    func noHighPriceDifference(paramsClosure: @escaping () -> SwapDifferenceModel?, locale: Locale) -> DataValidating

    func passesRealtimeQuoteValidation(
        params: SwapModel,
        remoteValidatingClosure: @escaping SwapRemoteValidatingClosure,
        onQuoteUpdate: @escaping (AssetExchangeQuote) -> Void,
        onInvalidQuote: @escaping (SwapModel.InvalidQuoteReason) -> Void,
        locale: Locale
    ) -> DataValidating

    func passesIntermediateEDValidation(
        params: SwapModel,
        remoteValidatingClosure: @escaping SwapInterEDValidatingClosure,
        locale: Locale
    ) -> DataValidating

    func noPoolTradeLimitExceeded(
        params: SwapModel,
        isValidationCurrent: @escaping () -> Bool,
        remoteValidatingClosure: @escaping SwapPoolTradeLimitValidatingClosure,
        poolTradeLimitAction: SwapPoolTradeLimitApplying?,
        locale: Locale
    ) -> DataValidating
}

final class SwapDataValidatorFactory: SwapDataValidatorFactoryProtocol {
    weak var view: ControllerBackedProtocol?

    var basePresentable: BaseErrorPresentable { presentable }

    let presentable: SwapErrorPresentable
    let balanceViewModelFactoryFacade: BalanceViewModelFactoryFacadeProtocol
    let percentFormatter: LocalizableResource<NumberFormatter>
    let exchangerRateBand: ExchangerRateBand?

    init(
        presentable: SwapErrorPresentable,
        balanceViewModelFactoryFacade: BalanceViewModelFactoryFacadeProtocol,
        percentFormatter: LocalizableResource<NumberFormatter>,
        exchangerRateBand: ExchangerRateBand? = nil
    ) {
        self.presentable = presentable
        self.balanceViewModelFactoryFacade = balanceViewModelFactoryFacade
        self.percentFormatter = percentFormatter
        self.exchangerRateBand = exchangerRateBand
    }

    // swiftlint:disable:next function_body_length cyclomatic_complexity
    func hasSufficientBalance(
        params: SwapModel,
        swapMaxAction: @escaping () -> Void,
        locale: Locale
    ) -> DataValidating {
        let insufficientReason = params.checkBalanceSufficiency()

        return ErrorConditionViolation(onError: { [weak self] in
            guard
                let view = self?.view,
                let reason = insufficientReason,
                let viewModelFactory = self?.balanceViewModelFactoryFacade else {
                return
            }

            switch reason {
            case .amountToHigh:
                self?.presentable.presentAmountTooHigh(from: view, locale: locale)
            case let .feeInNativeAsset(model):
                let available: String
                let fee: String

                if let utilityAsset = params.utilityChainAsset {
                    available = viewModelFactory.amountFromValue(
                        targetAssetInfo: utilityAsset.assetDisplayInfo,
                        value: model.available
                    ).value(for: locale)

                    fee = viewModelFactory.amountFromValue(
                        targetAssetInfo: utilityAsset.assetDisplayInfo,
                        value: model.fee
                    ).value(for: locale)
                } else {
                    available = ""
                    fee = ""
                }

                let params = SwapDisplayError.InsufficientBalanceDueFeeNativeAsset(
                    available: available,
                    fee: fee
                )

                self?.presentable.presentInsufficientBalance(
                    from: view,
                    reason: .dueFeeNativeAsset(params),
                    action: swapMaxAction,
                    locale: locale
                )
            case let .feeInPayAsset(model):
                let params = SwapDisplayError.InsufficientBalanceDueFeePayAsset(
                    available: viewModelFactory.amountFromValue(
                        targetAssetInfo: params.payChainAsset.assetDisplayInfo,
                        value: model.available
                    ).value(for: locale),
                    fee: viewModelFactory.amountFromValue(
                        targetAssetInfo: params.payChainAsset.assetDisplayInfo,
                        value: model.feeInPayAsset
                    ).value(for: locale)
                )

                self?.presentable.presentInsufficientBalance(
                    from: view,
                    reason: .dueFeePayAsset(params),
                    action: swapMaxAction,
                    locale: locale
                )
            case let .violatingConsumers(model):
                let minBalance: String
                let fee: String

                if let utilityChainAsset = params.utilityChainAsset {
                    minBalance = viewModelFactory.amountFromValue(
                        targetAssetInfo: utilityChainAsset.assetDisplayInfo,
                        value: model.minBalance
                    ).value(for: locale)

                    fee = viewModelFactory.amountFromValue(
                        targetAssetInfo: utilityChainAsset.assetDisplayInfo,
                        value: model.fee
                    ).value(for: locale)
                } else {
                    minBalance = ""
                    fee = ""
                }

                let params = SwapDisplayError.InsufficientBalanceDueConsumers(
                    minBalance: minBalance,
                    fee: fee
                )

                self?.presentable.presentInsufficientBalance(
                    from: view,
                    reason: .dueConsumers(params),
                    action: swapMaxAction,
                    locale: locale
                )
            case let .deliveryFee(model):
                let minBalance = params.utilityChainAsset.map {
                    viewModelFactory.amountFromValue(
                        targetAssetInfo: $0.assetDisplayInfo,
                        value: model.minBalance
                    ).value(for: locale)
                }

                self?.presentable.presentMinBalanceViolatedAfterOperation(
                    from: view,
                    minBalance: minBalance ?? "",
                    locale: locale
                )
            case let .originKeepAlive(model):
                let minBalance = viewModelFactory.amountFromValue(
                    targetAssetInfo: params.payChainAsset.assetDisplayInfo,
                    value: model.minBalance
                ).value(for: locale)

                self?.presentable.presentMinBalanceViolatedAfterOperation(
                    from: view,
                    minBalance: minBalance,
                    locale: locale
                )
            case let .collateralInUse(model):
                let reason: SwapDisplayError.CollateralInUse = if model.available > 0 {
                    .partiallyAvailable(
                        amount: viewModelFactory.amountFromValue(
                            targetAssetInfo: params.payChainAsset.assetDisplayInfo,
                            value: model.available
                        ).value(for: locale)
                    )
                } else {
                    .unavailable(symbol: params.payChainAsset.asset.symbol)
                }

                self?.presentable.presentCollateralInUse(from: view, reason: reason, locale: locale)
            }
        }, preservesCondition: {
            insufficientReason == nil
        })
    }

    func canReceive(params: SwapModel, locale: Locale) -> DataValidating {
        let cantReceiveReason = params.checkCanReceive()

        return ErrorConditionViolation(onError: { [weak self] in
            guard
                let view = self?.view,
                let reason = cantReceiveReason,
                let viewModelFactory = self?.balanceViewModelFactoryFacade else {
                return
            }

            switch reason {
            case let .existense(model):
                self?.presentable.presentMinBalanceViolatedToReceive(
                    from: view,
                    minBalance: viewModelFactory.amountFromValue(
                        targetAssetInfo: params.receiveChainAsset.assetDisplayInfo,
                        value: model.minBalance
                    ).value(for: locale),
                    locale: locale
                )
            case let .noProvider(model):
                self?.presentable.presentNoProviderForNonSufficientToken(
                    from: view,
                    utilityMinBalance: viewModelFactory.amountFromValue(
                        targetAssetInfo: model.utilityAsset.assetDisplayInfo,
                        value: model.minBalance
                    ).value(for: locale),
                    token: params.receiveChainAsset.asset.symbol,
                    network: params.receiveChainAsset.chain.name,
                    locale: locale
                )
            }

        }, preservesCondition: {
            cantReceiveReason == nil
        })
    }

    func noHighPriceDifference(paramsClosure: @escaping () -> SwapDifferenceModel?, locale: Locale) -> DataValidating {
        let params = paramsClosure()

        return WarningConditionViolation(
            onWarning: { [weak self] delegate in
                guard let self else {
                    return
                }

                let difference = params.flatMap { self.percentFormatter.value(for: locale).stringFromDecimal($0.diff) }

                presentable.presentHighPriceDifference(
                    from: view,
                    difference: difference ?? "",
                    proceedAction: {
                        delegate.didCompleteWarningHandling()
                    },
                    locale: locale
                )
            },
            preservesCondition: {
                guard let params else {
                    return true
                }

                switch params.attention {
                case .low:
                    return true
                case .medium, .high:
                    return false
                }
            }
        )
    }

    func noDustRemains(
        params: SwapModel,
        swapMaxAction: @escaping () -> Void,
        locale: Locale
    ) -> DataValidating {
        let dustReason = params.checkDustAfterSwap()

        return WarningConditionViolation(onWarning: { [weak self] delegate in
            guard
                let view = self?.view,
                let viewModelFactory = self?.balanceViewModelFactoryFacade,
                let reason = dustReason else {
                return
            }

            let errorReason: SwapDisplayError.DustRemains

            switch reason {
            case let .swap(model):
                let params = SwapDisplayError.DustRemainsDueSwap(
                    remaining: viewModelFactory.amountFromValue(
                        targetAssetInfo: params.payChainAsset.assetDisplayInfo,
                        value: model.dust
                    ).value(for: locale),
                    minBalance: viewModelFactory.amountFromValue(
                        targetAssetInfo: params.payChainAsset.assetDisplayInfo,
                        value: model.minBalance
                    ).value(for: locale)
                )

                errorReason = .dueSwap(params)
            }

            self?.presentable.presentDustRemains(
                from: view,
                reason: errorReason,
                swapMaxAction: swapMaxAction,
                proceedAction: {
                    delegate.didCompleteWarningHandling()
                },
                locale: locale
            )

        }, preservesCondition: {
            dustReason == nil
        })
    }

    // swiftlint:disable:next function_body_length
    func passesRealtimeQuoteValidation(
        params: SwapModel,
        remoteValidatingClosure: @escaping SwapRemoteValidatingClosure,
        onQuoteUpdate: @escaping (AssetExchangeQuote) -> Void,
        onInvalidQuote: @escaping (SwapModel.InvalidQuoteReason) -> Void,
        locale: Locale
    ) -> DataValidating {
        var reason: SwapModel.InvalidQuoteReason?
        let rateBand = exchangerRateBand

        return AsyncWarningConditionViolation(
            onWarning: { [weak self] delegate in
                guard
                    let reason = reason,
                    let view = self?.view,
                    let viewModelFactory = self?.balanceViewModelFactoryFacade else {
                    return
                }

                if case let .rateChange(rateUpdate) = reason, params.isExchangerQuote, rateBand == nil {
                    onQuoteUpdate(rateUpdate.newQuote)
                    delegate.didCompleteAsyncHandling()
                    return
                }

                onInvalidQuote(reason)

                switch reason {
                case let .rateChange(rateUpdate):
                    let amountsOut = params.comparableAmountsOut(
                        oldQuote: rateUpdate.oldQuote,
                        newQuote: rateUpdate.newQuote
                    )

                    let oldRate = Decimal.rateFromSubstrate(
                        amount1: rateUpdate.oldQuote.route.amountIn,
                        amount2: amountsOut.old,
                        precision1: params.payChainAsset.assetDisplayInfo.assetPrecision,
                        precision2: params.receiveChainAsset.assetDisplayInfo.assetPrecision
                    ) ?? 0

                    let oldRateString = viewModelFactory.rateFromValue(
                        mainSymbol: params.payChainAsset.asset.symbol,
                        targetAssetInfo: params.receiveChainAsset.assetDisplayInfo,
                        value: oldRate
                    ).value(for: locale)

                    let newRate = Decimal.rateFromSubstrate(
                        amount1: rateUpdate.newQuote.route.amountIn,
                        amount2: amountsOut.new,
                        precision1: params.payChainAsset.assetDisplayInfo.assetPrecision,
                        precision2: params.receiveChainAsset.assetDisplayInfo.assetPrecision
                    ) ?? 0

                    let newRateString = viewModelFactory.rateFromValue(
                        mainSymbol: params.payChainAsset.asset.symbol,
                        targetAssetInfo: params.receiveChainAsset.assetDisplayInfo,
                        value: newRate
                    ).value(for: locale)

                    self?.presentable.presentRateUpdated(
                        from: view,
                        oldRate: oldRateString,
                        newRate: newRateString,
                        onConfirm: {
                            onQuoteUpdate(rateUpdate.newQuote)
                            delegate.didCompleteAsyncHandling()
                        },
                        locale: locale
                    )

                case .noLiqudity:
                    self?.presentable.presentNotEnoughLiquidity(
                        from: view,
                        locale: locale
                    )
                case .routeChanged:
                    break
                }
            },
            preservesCondition: { preservationCallback in
                params.asyncCheckQuoteValidity(remoteValidatingClosure, rateBand: rateBand) { result in
                    let preserves = result == nil
                    reason = result

                    preservationCallback(preserves)
                }
            }
        )
    }

    func passesIntermediateEDValidation(
        params: SwapModel,
        remoteValidatingClosure: @escaping SwapInterEDValidatingClosure,
        locale: Locale
    ) -> DataValidating {
        var reason: SwapInterEDNotMet?

        return AsyncErrorConditionViolation(
            onError: { [weak self] in
                guard
                    let reason,
                    let operations = params.quote?.metaOperations,
                    let viewModelFactory = self?.balanceViewModelFactoryFacade,
                    let view = self?.view
                else {
                    return
                }

                let amount = reason.comparedAmount
                let outAssetDisplayInfo = operations[reason.operationIndex].assetOut.assetDisplayInfo

                let amountString = viewModelFactory.amountFromValue(
                    targetAssetInfo: outAssetDisplayInfo,
                    value: amount.decimal(assetInfo: outAssetDisplayInfo)
                ).value(for: locale)

                let minBalanceString: String = switch reason.minBalanceResult {
                case let .success(minBalance):
                    viewModelFactory.amountFromValue(
                        targetAssetInfo: outAssetDisplayInfo,
                        value: minBalance.decimal(assetInfo: outAssetDisplayInfo)
                    ).value(for: locale)
                case .failure:
                    ""
                }

                self?.presentable.presentIntemediateAmountBelowMinimum(
                    from: view,
                    amount: amountString,
                    minAmount: minBalanceString,
                    locale: locale
                )

            },
            preservesCondition: { preservationCallback in
                guard let operations = params.quote?.metaOperations else {
                    preservationCallback(true)
                    return
                }

                let closureParams = SwapInterEDValidatingParams(operations: operations) { result in
                    let preserves = result == nil
                    reason = result

                    preservationCallback(preserves)
                }

                remoteValidatingClosure(closureParams)
            }
        )
    }
}
