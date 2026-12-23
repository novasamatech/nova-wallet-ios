import Foundation
import Operation_iOS

final class ExchangerOperationPrototype: AssetExchangeBaseOperationPrototype {
    let executionTimeEstimator: AssetExchangeTimeEstimating

    init(assetIn: ChainAsset, assetOut: ChainAsset, executionTimeEstimator: AssetExchangeTimeEstimating) {
        self.executionTimeEstimator = executionTimeEstimator

        super.init(assetIn: assetIn, assetOut: assetOut)
    }
}

private extension ExchangerOperationPrototype {
    enum Constants {
        static let substrateDepositCostInUsdt: Decimal = 0.01
        static let evmDepositCostInUsdt: Decimal = 0.5
        static let evmFallbackBlockTime: TimeInterval = 12
    }

    var depositChain: ChainModel {
        assetIn.chain
    }
}

extension ExchangerOperationPrototype: AssetExchangeOperationPrototypeProtocol {
    func estimatedCostInUsdt(using _: AssetExchageUsdtConverting) throws -> Decimal {
        depositChain.isPureEvm ? Constants.evmDepositCostInUsdt : Constants.substrateDepositCostInUsdt
    }

    func estimatedExecutionTimeWrapper(hasNextOperation _: Bool) -> CompoundOperationWrapper<TimeInterval> {
        guard depositChain.isPureEvm else {
            return executionTimeEstimator.totalTimeWrapper(for: [depositChain.chainId])
        }

        let blockTime = depositChain.defaultBlockTimeMillis.map { TimeInterval($0).seconds }

        return .createWithResult(blockTime ?? Constants.evmFallbackBlockTime)
    }
}
