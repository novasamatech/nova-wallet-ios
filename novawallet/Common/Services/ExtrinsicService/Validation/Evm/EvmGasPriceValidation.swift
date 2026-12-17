import Foundation
import BigInt

final class EvmGasPriceValidationProvider {
    let model: EvmFeeModel
    let automatic: EvmFeeModel?
    let presentable: EvmValidationErrorPresentable
    let balanceViewModelFactory: BalanceViewModelFactoryProtocol
    let assetInfo: AssetBalanceDisplayInfo

    init(
        presentable: EvmValidationErrorPresentable,
        balanceViewModelFactory: BalanceViewModelFactoryProtocol,
        assetInfo: AssetBalanceDisplayInfo,
        model: EvmFeeModel,
        automatic: EvmFeeModel?
    ) {
        self.presentable = presentable
        self.balanceViewModelFactory = balanceViewModelFactory
        self.assetInfo = assetInfo
        self.model = model
        self.automatic = automatic
    }
}

extension EvmGasPriceValidationProvider: ExtrinsicValidationProviderProtocol {
    func getValidations(
        for view: ControllerBackedProtocol?,
        onRefresh: @escaping () -> Void,
        locale: Locale
    ) -> DataValidating? {
        guard let automatic, let reference = model.highFeeReference(comparedTo: automatic) else {
            return nil
        }

        let maximum = model.reserve.decimal(assetInfo: assetInfo)
        let estimate = reference.decimal(assetInfo: assetInfo)
        let params = EvmGasValidatedParams(
            maximum: balanceViewModelFactory.amountFromValue(maximum, roundingMode: .up).value(for: locale),
            automatic: balanceViewModelFactory.amountFromValue(estimate, roundingMode: .up).value(for: locale)
        )

        return WarningConditionViolation(onWarning: { [presentable] delegate in
            presentable.presentFeeToHigh(
                for: view,
                params: params,
                onRefresh: onRefresh,
                onProceed: {
                    delegate.didCompleteWarningHandling()
                },
                locale: locale
            )
        }, preservesCondition: { false })
    }
}

extension EvmFeeModel {
    func highFeeReference(comparedTo automatic: EvmFeeModel) -> BigUInt? {
        if 2 * reserve >= 3 * automatic.reserve {
            return automatic.reserve
        }

        return 2 * fee >= 3 * automatic.fee ? automatic.fee : nil
    }
}
