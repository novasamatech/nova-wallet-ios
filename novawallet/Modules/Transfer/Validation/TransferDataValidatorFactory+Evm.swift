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

        return ErrorConditionViolation(onError: {
            let formatter = AssetBalanceFormatterFactory().createFeeTokenFormatter(for: asset)
            let maximum = reserve.decimal(assetInfo: asset)
            let amount = formatter.value(for: locale).stringFromDecimal(maximum) ?? ""
            onInsufficientEvmReserve(amount, locale)
        }, preservesCondition: {
            spending + reserve <= balance
        })
    }
}

extension TransferConfirmWireframeProtocol {
    func presentInsufficientReserve(from view: ControllerBackedProtocol, amount: String, locale: Locale) {
        let strings = R.string(preferredLanguages: locale.rLanguages).localizable
        present(
            message: strings.evmInsufficientReserveMessage(amount),
            title: strings.commonInsufficientBalance(),
            closeAction: strings.commonClose(),
            from: view
        )
    }
}
