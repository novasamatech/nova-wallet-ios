import BigInt
import Foundation
import Foundation_iOS

final class SubtensorValidationFactory {
    weak var view: ControllerBackedProtocol?

    var basePresentable: BaseErrorPresentable {
        presentable
    }

    let presentable: SubtensorErrorPresentable
    let assetDisplayInfo: AssetBalanceDisplayInfo
    let priceAssetInfoFactory: PriceAssetInfoFactoryProtocol

    private(set) lazy var balanceViewModelFactory: BalanceViewModelFactoryProtocol = BalanceViewModelFactory(
        targetAssetInfo: assetDisplayInfo,
        priceAssetInfoFactory: priceAssetInfoFactory
    )

    private lazy var balanceViewModelFacade = BalanceViewModelFactoryFacade(
        priceAssetInfoFactory: priceAssetInfoFactory
    )

    private let formatterFactory = AssetBalanceFormatterFactory()

    init(
        presentable: SubtensorErrorPresentable,
        assetDisplayInfo: AssetBalanceDisplayInfo,
        priceAssetInfoFactory: PriceAssetInfoFactoryProtocol
    ) {
        self.presentable = presentable
        self.assetDisplayInfo = assetDisplayInfo
        self.priceAssetInfoFactory = priceAssetInfoFactory
    }

    func formatAmount(_ value: Balance, locale: Locale) -> String {
        let decimal = Decimal.fromSubstrateAmount(
            value,
            precision: assetDisplayInfo.assetPrecision
        ) ?? 0

        return balanceViewModelFactory.amountFromValue(decimal).value(for: locale)
    }

    func formatRequiredAmount(_ value: Balance, locale: Locale) -> String {
        let decimal = Decimal.fromSubstrateAmount(
            value,
            precision: assetDisplayInfo.assetPrecision
        ) ?? 0

        return balanceViewModelFactory.amountFromValue(decimal, roundingMode: .up).value(for: locale)
    }

    func formatAmount(
        _ value: Balance,
        assetDisplayInfo: AssetBalanceDisplayInfo?,
        locale: Locale
    ) -> String {
        guard let assetDisplayInfo, assetDisplayInfo != self.assetDisplayInfo else {
            return formatAmount(value, locale: locale)
        }

        let decimal = Decimal.fromSubstrateAmount(
            value,
            precision: assetDisplayInfo.assetPrecision
        ) ?? 0

        return balanceViewModelFacade.amountFromValue(
            targetAssetInfo: assetDisplayInfo,
            value: decimal
        ).value(for: locale)
    }

    func errorCondition(
        presenting present: @escaping (SubtensorValidationFactory, ControllerBackedProtocol) -> Void,
        preservesCondition: @escaping () -> Bool
    ) -> DataValidating {
        ErrorConditionViolation(onError: { [weak self] in
            guard let self, let view else {
                return
            }

            present(self, view)
        }, preservesCondition: preservesCondition)
    }

    private func formatImpact(_ impact: BigRational, locale: Locale) -> String {
        let formatter = NumberFormatter.percentSingle
        formatter.locale = locale

        return formatter.stringFromDecimal(impact.decimalOrZeroValue) ?? ""
    }

    private func displayedMinimumStake(requiredStake: Balance, novaFeeRate: BigRational?) -> Balance {
        let grossStake = novaFeeRate.flatMap { try? SubtensorNovaFeeCalculator.grossUp(net: requiredStake, rate: $0) }

        return grossStake ?? requiredStake
    }

    private func formatRate(
        _ quote: SubtensorTradeQuote,
        alphaDisplayInfo: AssetBalanceDisplayInfo,
        locale: Locale
    ) -> String {
        let isStake = if case .stake = quote.quote.args.direction { true } else { false }

        return formatterFactory.subtensorSwapRate(
            amountIn: quote.amountIn,
            amountOut: quote.expectedOut,
            inInfo: isStake ? assetDisplayInfo : alphaDisplayInfo,
            outInfo: isStake ? alphaDisplayInfo : assetDisplayInfo,
            locale: locale
        ) ?? ""
    }

    private func presentQuoteChange(
        _ change: SubtensorQuoteChange,
        context: SubtensorQuoteValidatingContext,
        delegate: DataValidatingDelegate,
        observer: DataValidationObserving?,
        locale: Locale
    ) {
        guard let view else {
            return
        }

        switch change {
        case let .rateChange(_, new) where context.onPriceMoved != nil:
            context.onPriceMoved?(new)
        case let .rateChange(old, new):
            observer?.didObserveValidation(.asyncOutcome(.rateUpdateShown), runner: ObjectIdentifier(delegate))
            context.onRateUpdateShown?()
            presentable.presentRateUpdated(
                from: view,
                oldRate: formatRate(old, alphaDisplayInfo: context.alphaDisplayInfo, locale: locale),
                newRate: formatRate(new, alphaDisplayInfo: context.alphaDisplayInfo, locale: locale),
                onConfirm: {
                    context.onQuoteUpdate(new)
                    delegate.didCompleteAsyncHandling()
                },
                locale: locale
            )
        case .unavailable:
            observer?.didObserveValidation(.asyncOutcome(.liquidityUnavailable), runner: ObjectIdentifier(delegate))
            context.onLiquidityShown?()
            presentable.presentNotEnoughLiquidity(from: view, locale: locale)
        }
    }

    private func checkRealtimeQuote(
        _ context: SubtensorQuoteValidatingContext?,
        completion: @escaping (SubtensorQuoteChange?) -> Void
    ) {
        guard let context, let current = context.latestQuote, let limit = context.acknowledgedLimit else {
            completion(.unavailable)
            return
        }

        context.loadingView?.didStartLoading()

        context.onQuoteRequest { result in
            switch result {
            case let .success(new) where new.isFillable(atLimit: new.tighterLimit(than: limit)):
                context.onQuoteVerified?(new)
                completion(nil)
            case let .success(new):
                context.loadingView?.didStopLoading()
                completion(.rateChange(old: current, new: new))
            case .failure:
                context.loadingView?.didStopLoading()
                completion(.unavailable)
            }
        }
    }
}

private enum SubtensorQuoteChange {
    case rateChange(old: SubtensorTradeQuote, new: SubtensorTradeQuote)
    case unavailable
}

extension SubtensorValidationFactory: SubtensorValidationFactoryProtocol {
    func hasPreflight(
        _ preflight: SubtensorPreflight?,
        locale: Locale,
        onRetry: @escaping () -> Void
    ) -> DataValidating {
        ErrorConditionViolation(onError: { [weak self] in
            guard let self, let view else {
                return
            }

            presentable.presentPreflightNotReceived(view, onRetry: onRetry, locale: locale)
        }, preservesCondition: {
            preflight != nil
        })
    }

    func subnetTradesAvailable(
        tradesUnavailable: Bool,
        locale: Locale
    ) -> DataValidating {
        ErrorConditionViolation(onError: { [weak self] in
            guard let self, let view else {
                return
            }

            presentable.presentSubnetTradesUnavailable(view, locale: locale)
        }, preservesCondition: {
            !tradesUnavailable
        }).identified(as: .tradesAvailable)
    }

    func hasQuote(
        _ quote: SubtensorTradeQuote?,
        locale: Locale
    ) -> DataValidating {
        ErrorConditionViolation(onError: { [weak self] in
            guard let self, let view else {
                return
            }

            presentable.presentNotEnoughLiquidity(from: view, locale: locale)
        }, preservesCondition: {
            quote != nil
        }).identified(as: .quoteAvailable)
    }

    func passesRealtimeQuote(
        _ context: SubtensorQuoteValidatingContext?,
        locale: Locale
    ) -> DataValidating {
        var change: SubtensorQuoteChange?

        return AsyncWarningConditionViolation(
            onWarning: { [weak self, weak observer = DataValidationScope.currentObserver] delegate in
                guard let self, let context, let change else {
                    return
                }

                presentQuoteChange(change, context: context, delegate: delegate, observer: observer, locale: locale)
            },
            preservesCondition: { [weak self] callback in
                self?.checkRealtimeQuote(context) { result in
                    change = result

                    callback(result == nil)
                }
            }
        ).identified(as: .realtimeQuote)
    }

    func orderWithinSlippageTolerance(
        quote: SubtensorTradeQuote?,
        limitPrice: Balance?,
        locale: Locale
    ) -> DataValidating {
        errorCondition(presenting: { factory, view in
            factory.presentable.presentSelfImpact(view, locale: locale)
        }, preservesCondition: {
            guard let quote, let limitPrice else {
                return true
            }

            return quote.isFillable(atLimit: limitPrice)
        }).identified(as: .slippageTolerance)
    }

    func priceImpactAcceptable(
        quote: SubtensorTradeQuote?,
        locale: Locale
    ) -> DataValidating {
        WarningConditionViolation(onWarning: { [weak self] delegate in
            guard let self, let view else {
                return
            }

            let impact = quote?.quote.priceImpact ?? BigRational(numerator: 0, denominator: 1)

            presentable.presentHighPriceImpact(
                view,
                impact: formatImpact(impact, locale: locale),
                action: {
                    delegate.didCompleteWarningHandling()
                },
                locale: locale
            )
        }, preservesCondition: {
            guard let impact = quote?.quote.priceImpact else {
                return true
            }

            return !SubtensorFlowConstants.isHighPriceImpact(impact)
        }).identified(as: .priceImpact)
    }

    func respectsFeeReserve(
        amount: Balance?,
        transferable: Balance?,
        networkFee: Balance?,
        locale: Locale
    ) -> DataValidating {
        errorCondition(presenting: { factory, view in
            let maxAmount = SubtensorAmountPolicy.maxBuyOrStake(
                transferable: transferable ?? 0,
                networkFee: networkFee ?? 0
            )

            factory.presentable.presentFeeReserveViolated(
                view,
                maxAmount: factory.formatAmount(maxAmount, locale: locale),
                reserve: factory.formatAmount(SubtensorNovaFeeConstants.feeReserve, locale: locale),
                locale: locale
            )
        }, preservesCondition: {
            guard let amount, let transferable else {
                return false
            }

            return amount <= SubtensorAmountPolicy.maxBuyOrStake(
                transferable: transferable,
                networkFee: networkFee ?? 0
            )
        }).identified(as: .feeReserve)
    }

    func hasMinStakeAmount(
        stakedAmount: Balance?,
        minStake: Balance?,
        quotedSwapFee: Balance?,
        novaFeeRate: BigRational?,
        locale: Locale
    ) -> DataValidating {
        errorCondition(presenting: { factory, view in
            let displayedMinimum = factory.displayedMinimumStake(
                requiredStake: (minStake ?? 0) + (quotedSwapFee ?? 0),
                novaFeeRate: novaFeeRate
            )

            factory.presentable.presentStakeAmountTooLow(
                view,
                minimum: factory.formatRequiredAmount(displayedMinimum, locale: locale),
                locale: locale
            )
        }, preservesCondition: {
            guard let stakedAmount, let minStake else {
                return false
            }

            return stakedAmount >= minStake + (quotedSwapFee ?? 0)
        }).identified(as: .minStake)
    }

    func hotkeyIsRegistered(
        hotkeyExists: Bool?,
        locale: Locale
    ) -> DataValidating {
        errorCondition(presenting: { factory, view in
            factory.presentable.presentHotkeyNotFound(view, locale: locale)
        }, preservesCondition: {
            hotkeyExists == true
        })
    }

    func subnetStakingEnabled(
        subnetExists: Bool?,
        subtokenEnabled: Bool?,
        locale: Locale
    ) -> DataValidating {
        errorCondition(presenting: { factory, view in
            factory.presentable.presentSubnetDisabled(view, locale: locale)
        }, preservesCondition: {
            subnetExists == true && subtokenEnabled == true
        })
    }

    func noColdkeySwapInProgress(
        hasAnnouncement: Bool?,
        locale: Locale
    ) -> DataValidating {
        errorCondition(presenting: { factory, view in
            factory.presentable.presentColdkeySwapInProgress(view, locale: locale)
        }, preservesCondition: {
            hasAnnouncement == false
        })
    }

    func safeModeInactive(
        safeModeActive: Bool?,
        locale: Locale
    ) -> DataValidating {
        errorCondition(presenting: { factory, view in
            factory.presentable.presentSafeModeActive(view, locale: locale)
        }, preservesCondition: {
            safeModeActive == false
        })
    }
}
