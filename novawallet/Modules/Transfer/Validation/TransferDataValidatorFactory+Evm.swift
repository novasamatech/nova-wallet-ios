import Foundation
import BigInt
import Foundation_iOS

extension TransferDataValidatorFactoryProtocol {
    func canPayTransferFee(
        balance: BigUInt?,
        fee: ExtrinsicFeeProtocol?,
        spendingAmount: Decimal?,
        asset: AssetBalanceDisplayInfo,
        locale: Locale
    ) -> DataValidating {
        guard
            let onInsufficientEvmReserve,
            let balance,
            let reserve = fee?.amountForCurrentAccount,
            let spending = (spendingAmount ?? 0).toSubstrateAmount(precision: asset.assetPrecision)
        else {
            return canPayFeeSpendingAmountInPlank(
                balance: balance,
                fee: fee,
                spendingAmount: spendingAmount,
                asset: asset,
                locale: locale
            )
        }

        return ErrorConditionViolation(onError: { [weak self] in
            let formatter = AssetBalanceFormatterFactory().createFeeTokenFormatter(for: asset)
            let maximum = reserve.decimal(assetInfo: asset)
            let amount = formatter.value(for: locale).stringFromDecimal(maximum) ?? ""
            let offer = self?.feeTokenOffer(
                for: fee?.payerAccountId,
                originAccountId: fee?.originAccountId,
                locale: locale
            )
            onInsufficientEvmReserve(amount, offer, locale)
        }, preservesCondition: {
            spending + reserve <= balance
        })
    }
}

extension TransferConfirmWireframeProtocol {
    func presentInsufficientReserve(
        from view: ControllerBackedProtocol,
        amount: String,
        getToken: FeeTokenOffer?,
        locale: Locale
    ) {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable
        presentFeeAlert(
            title: strings.commonInsufficientBalance(),
            message: strings.evmInsufficientReserveMessage(amount),
            getToken: getToken,
            from: view,
            locale: locale
        )
    }
}
