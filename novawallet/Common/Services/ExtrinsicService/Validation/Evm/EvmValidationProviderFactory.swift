import Foundation

protocol EvmValidationProviderFactoryProtocol {
    func createGasPriceValidation(
        for model: EvmFeeModel,
        comparingTo automatic: EvmFeeModel?
    ) -> ExtrinsicValidationProviderProtocol
}

extension EvmValidationProviderFactoryProtocol {
    func createGasPriceValidation(for model: EvmFeeModel) -> ExtrinsicValidationProviderProtocol {
        createGasPriceValidation(for: model, comparingTo: nil)
    }
}

final class EvmValidationProviderFactory {
    let presentable: EvmValidationErrorPresentable
    let balanceViewModelFactory: BalanceViewModelFactoryProtocol
    let assetInfo: AssetBalanceDisplayInfo

    init(
        presentable: EvmValidationErrorPresentable,
        balanceViewModelFactory: BalanceViewModelFactoryProtocol,
        assetInfo: AssetBalanceDisplayInfo
    ) {
        self.presentable = presentable
        self.balanceViewModelFactory = balanceViewModelFactory
        self.assetInfo = assetInfo
    }
}

extension EvmValidationProviderFactory: EvmValidationProviderFactoryProtocol {
    func createGasPriceValidation(
        for model: EvmFeeModel,
        comparingTo automatic: EvmFeeModel?
    ) -> ExtrinsicValidationProviderProtocol {
        EvmGasPriceValidationProvider(
            presentable: presentable,
            balanceViewModelFactory: balanceViewModelFactory,
            assetInfo: assetInfo,
            model: model,
            automatic: automatic
        )
    }
}
