import Foundation
import Operation_iOS
import CoreData
import BigInt

final class SwapHistoryRecordMapper {
    var entityIdentifierFieldName: String { #keyPath(CDSwapHistoryRecord.localId) }

    typealias DataProviderModel = SwapHistoryRecord
    typealias CoreDataEntity = CDSwapHistoryRecord
}

extension SwapHistoryRecordMapper: CoreDataMapperProtocol {
    func transform(entity: CoreDataEntity) throws -> DataProviderModel {
        guard
            let localId = entity.localId.flatMap(UUID.init(uuidString:)),
            let metaId = entity.metaId,
            let createdAt = entity.createdAt,
            let payChainId = entity.payChainId,
            let receiveChainId = entity.receiveChainId,
            let feeChainId = entity.feeChainId,
            let amountIn = entity.amountIn.flatMap({ BigUInt($0) }),
            let amountOutEstimate = entity.amountOutEstimate.flatMap({ BigUInt($0) }),
            let routeKind = entity.routeKind.flatMap(SwapHistoryRouteKind.init(rawValue:)),
            let status = entity.status.flatMap(SwapHistoryStatus.init(rawValue:)),
            let legs = entity.legs else {
            throw CommonError.dataCorruption
        }

        return SwapHistoryRecord(
            localId: localId,
            metaId: metaId,
            createdAt: createdAt,
            payChainAssetId: Self.chainAssetId(chainId: payChainId, assetId: entity.payAssetId),
            receiveChainAssetId: Self.chainAssetId(chainId: receiveChainId, assetId: entity.receiveAssetId),
            feeChainAssetId: Self.chainAssetId(chainId: feeChainId, assetId: entity.feeAssetId),
            amountIn: amountIn,
            amountOutEstimate: amountOutEstimate,
            amountOutActual: try entity.amountOutActual.map { try BigUInt($0).mapOrThrow(CommonError.dataCorruption) },
            networkFee: try entity.networkFee.map { try BigUInt($0).mapOrThrow(CommonError.dataCorruption) },
            analyticsAmountBucket: entity.analyticsAmountBucket,
            routeKind: routeKind,
            status: status,
            legs: try JSONDecoder().decode([SwapHistoryLeg].self, from: legs),
            txHashes: Self.txHashes(of: entity),
            order: try entity.orderId.map { try Self.order(withId: $0, from: entity) },
            fiatPrices: try entity.fiatPrices.map { try JSONDecoder().decode(SwapHistoryFiatPrices.self, from: $0) }
        )
    }

    func populate(
        entity: CoreDataEntity,
        from model: DataProviderModel,
        using _: NSManagedObjectContext
    ) throws {
        entity.localId = model.identifier
        entity.metaId = model.metaId
        entity.createdAt = model.createdAt
        entity.payChainId = model.payChainAssetId.chainId
        entity.payAssetId = Int32(bitPattern: model.payChainAssetId.assetId)
        entity.receiveChainId = model.receiveChainAssetId.chainId
        entity.receiveAssetId = Int32(bitPattern: model.receiveChainAssetId.assetId)
        entity.feeChainId = model.feeChainAssetId.chainId
        entity.feeAssetId = Int32(bitPattern: model.feeChainAssetId.assetId)
        entity.amountIn = String(model.amountIn)
        entity.amountOutEstimate = String(model.amountOutEstimate)
        entity.amountOutActual = model.amountOutActual.map { String($0) }
        entity.networkFee = model.networkFee.map { String($0) }
        entity.analyticsAmountBucket = model.analyticsAmountBucket
        entity.routeKind = model.routeKind.rawValue
        entity.status = model.status.rawValue
        entity.legs = try JSONEncoder().encode(model.legs)
        entity.txHashes = try JSONEncoder().encode(model.txHashes)
        entity.fiatPrices = try model.fiatPrices.map { try JSONEncoder().encode($0) }

        if let order = model.order {
            try Self.apply(order, to: entity)
        }
    }
}

extension SwapHistoryRecordMapper {
    static func txHashes(of entity: CoreDataEntity) -> [SwapHistoryTxHash] {
        guard let data = entity.txHashes else {
            return []
        }

        if let txHashes = try? JSONDecoder().decode([SwapHistoryTxHash].self, from: data) {
            return txHashes
        }

        guard let chainId = entity.payChainId, let hashes = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }

        let kind: SwapHistoryTxHash.Kind = entity.status == SwapHistoryStatus.failed.rawValue ? .failed : .delayed

        return hashes.map { SwapHistoryTxHash(chainId: chainId, hash: $0, kind: kind) }
    }

    static func apply(_ order: ExchangerOrderRecord, to entity: CoreDataEntity) throws {
        entity.orderId = order.orderId
        entity.orderPayChainId = order.payAsset.chainId
        entity.orderPayAssetId = Int32(bitPattern: order.payAsset.assetId)
        entity.orderReceiveChainId = order.receiveAsset.chainId
        entity.orderReceiveAssetId = Int32(bitPattern: order.receiveAsset.assetId)
        entity.payAmount = order.payAmount.stringValue
        entity.depositAddress = order.depositAddress
        entity.payoutAddress = order.payoutAddress
        entity.refundAddress = order.refundAddress
        entity.localPhase = order.localPhase.rawValue
        entity.depositTxHash = order.depositTxHash
        entity.finalHandledAt = order.finalHandledAt

        try apply(order.tracked, to: entity)
    }

    static func apply(_ tracked: ExchangerOrderTrackedState, to entity: CoreDataEntity) throws {
        entity.backendState = tracked.state.rawValue
        entity.pollAfterSeconds = Int32(clamping: tracked.pollAfterSeconds)
        entity.nextCheckAt = tracked.nextCheckAt
        entity.orderCreatedAt = tracked.createdAt
        entity.updatedAt = tracked.updatedAt
        entity.payAmountActual = tracked.payAmountActual?.stringValue
        entity.receiveExpected = tracked.receiveExpected?.stringValue
        entity.receiveActual = tracked.receiveActual?.stringValue
        entity.providerDepositTxHash = tracked.providerDepositTxHash
        entity.payoutTxHash = tracked.payoutTxHash
        entity.refundAmount = tracked.refundAmount?.stringValue
        entity.refundTxHash = tracked.refundTxHash
        entity.stageReachedAt = try JSONEncoder().encode(tracked.stageReachedAt)
        entity.notFoundSince = tracked.notFoundSince
        entity.notFoundLastAt = tracked.notFoundLastAt
        entity.notFoundCount = Int32(clamping: tracked.notFoundCount)
    }
}

private extension SwapHistoryRecordMapper {
    static func chainAssetId(chainId: ChainModel.Id, assetId: Int32) -> ChainAssetId {
        ChainAssetId(chainId: chainId, assetId: UInt32(bitPattern: assetId))
    }

    static func amount(from text: String?) throws -> ExchangerAmount? {
        try text.map { try ExchangerAmount(text: $0).mapOrThrow(CommonError.dataCorruption) }
    }

    static func order(withId orderId: String, from entity: CoreDataEntity) throws -> ExchangerOrderRecord {
        guard
            let payChainId = entity.orderPayChainId,
            let receiveChainId = entity.orderReceiveChainId,
            let payAmount = entity.payAmount.flatMap(ExchangerAmount.init(text:)),
            let depositAddress = entity.depositAddress,
            let payoutAddress = entity.payoutAddress,
            let refundAddress = entity.refundAddress,
            let localPhase = entity.localPhase.flatMap(ExchangerLocalPhase.init(rawValue:)),
            let backendState = entity.backendState,
            let nextCheckAt = entity.nextCheckAt else {
            throw CommonError.dataCorruption
        }

        return ExchangerOrderRecord(
            orderId: orderId,
            payAsset: chainAssetId(chainId: payChainId, assetId: entity.orderPayAssetId),
            receiveAsset: chainAssetId(chainId: receiveChainId, assetId: entity.orderReceiveAssetId),
            payAmount: payAmount,
            depositAddress: depositAddress,
            payoutAddress: payoutAddress,
            refundAddress: refundAddress,
            localPhase: localPhase,
            depositTxHash: entity.depositTxHash,
            finalHandledAt: entity.finalHandledAt,
            tracked: ExchangerOrderTrackedState(
                state: ExchangerOrderState(rawValue: backendState),
                pollAfterSeconds: Int(entity.pollAfterSeconds),
                nextCheckAt: nextCheckAt,
                createdAt: entity.orderCreatedAt,
                updatedAt: entity.updatedAt,
                payAmountActual: try amount(from: entity.payAmountActual),
                receiveExpected: try amount(from: entity.receiveExpected),
                receiveActual: try amount(from: entity.receiveActual),
                providerDepositTxHash: entity.providerDepositTxHash,
                payoutTxHash: entity.payoutTxHash,
                refundAmount: try amount(from: entity.refundAmount),
                refundTxHash: entity.refundTxHash,
                stageReachedAt: try entity.stageReachedAt.map {
                    try JSONDecoder().decode([String: Date].self, from: $0)
                } ?? [:],
                notFoundSince: entity.notFoundSince,
                notFoundLastAt: entity.notFoundLastAt,
                notFoundCount: Int(entity.notFoundCount)
            )
        )
    }
}
