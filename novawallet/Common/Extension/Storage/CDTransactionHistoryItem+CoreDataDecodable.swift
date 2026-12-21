import Foundation
import Operation_iOS
import CoreData

extension CDTransactionItem: CoreDataCodable {
    public func populate(from decoder: Decoder, using context: NSManagedObjectContext) throws {
        let container = try decoder.container(keyedBy: TransactionHistoryItem.CodingKeys.self)

        let sourceValue = try container.decode(TransactionHistoryItemSource.self, forKey: .source)
        let incomingStatus = try container.decode(Int16.self, forKey: .status)
        let incoming = TransactionHistoryItem.Status(rawValue: incomingStatus) ?? .pending

        if sourceValue != .substrate, !isInserted, try !applyEvmUpdate(incoming, from: container) {
            return
        }

        identifier = try container.decode(String.self, forKey: .identifier)
        source = sourceValue.rawValue
        chainId = try container.decode(String.self, forKey: .chainId)

        let assetId = try container.decode(UInt32.self, forKey: .assetId)
        self.assetId = Int32(bitPattern: assetId)

        txHash = try container.decode(String.self, forKey: .txHash)

        sender = try container.decode(String.self, forKey: .sender)
        receiver = try container.decodeIfPresent(String.self, forKey: .receiver)
        amountInPlank = try container.decodeIfPresent(String.self, forKey: .amountInPlank)

        status = incomingStatus
        try populateResult(from: container)

        if let feeAssetId = try container.decodeIfPresent(UInt32.self, forKey: .feeAssetId) {
            self.feeAssetId = NSNumber(value: feeAssetId)
        } else {
            feeAssetId = nil
        }
        let callPath = try container.decode(CallCodingPath.self, forKey: .callPath)
        callName = callPath.callName
        moduleName = callPath.moduleName

        call = try container.decodeIfPresent(Data.self, forKey: .call)

        if let nonce = try container.decodeIfPresent(String.self, forKey: .nonce) {
            self.nonce = nonce
        }

        if let swapContainer = try? container.nestedContainer(keyedBy: SwapHistoryData.CodingKeys.self, forKey: .swap) {
            if swap == nil {
                let newSwap = CDTransactionSwapItem(context: context)
                newSwap.transaction = self
                swap = newSwap
            }
            swap?.amountIn = try swapContainer.decode(String.self, forKey: .amountIn)
            swap?.amountOut = try swapContainer.decode(String.self, forKey: .amountOut)

            let assetIdIn = try swapContainer.decodeIfPresent(UInt32.self, forKey: .assetIdIn)
            swap?.assetIdIn = assetIdIn.map { NSNumber(value: Int32(bitPattern: $0)) }

            let assetIdOut = try swapContainer.decodeIfPresent(UInt32.self, forKey: .assetIdOut)
            swap?.assetIdOut = assetIdOut.map { NSNumber(value: Int32(bitPattern: $0)) }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: TransactionHistoryItem.CodingKeys.self)

        let feeAssetId = feeAssetId.map { UInt32(bitPattern: $0.int32Value) }

        try container.encodeIfPresent(identifier, forKey: .identifier)
        try container.encodeIfPresent(TransactionHistoryItemSource(rawValue: source), forKey: .source)
        try container.encodeIfPresent(chainId, forKey: .chainId)
        try container.encode(UInt32(bitPattern: assetId), forKey: .assetId)
        try container.encodeIfPresent(txHash, forKey: .txHash)
        try container.encodeIfPresent(sender, forKey: .sender)
        try container.encodeIfPresent(receiver, forKey: .receiver)
        try container.encodeIfPresent(amountInPlank, forKey: .amountInPlank)
        try container.encodeIfPresent(status, forKey: .status)
        try container.encodeIfPresent(timestamp, forKey: .timestamp)
        try container.encodeIfPresent(fee, forKey: .fee)
        try container.encodeIfPresent(feeAssetId, forKey: .feeAssetId)
        try container.encodeIfPresent(blockNumber?.uint64Value, forKey: .blockNumber)
        try container.encodeIfPresent(txIndex?.int16Value, forKey: .txIndex)

        if let moduleName = moduleName, let callName = callName {
            let callPath = CallCodingPath(moduleName: moduleName, callName: callName)
            try container.encode(callPath, forKey: .callPath)
        }

        try container.encodeIfPresent(call, forKey: .call)
        try container.encodeIfPresent(nonce, forKey: .nonce)

        if let swap = swap {
            var nestedSwap = container.nestedContainer(keyedBy: SwapHistoryData.CodingKeys.self, forKey: .swap)
            try nestedSwap.encode(swap.amountIn, forKey: .amountIn)
            try nestedSwap.encode(swap.amountOut, forKey: .amountOut)
            try nestedSwap.encodeIfPresent(
                swap.assetIdIn.map { UInt32(bitPattern: $0.int32Value) },
                forKey: .assetIdIn
            )

            try nestedSwap.encodeIfPresent(
                swap.assetIdOut.map { UInt32(bitPattern: $0.int32Value) },
                forKey: .assetIdOut
            )
        }
    }
}

extension CDTransactionItem {
    var isERC20Transfer: Bool {
        moduleName == ERC20TransferEvent.tokenType && callName == ERC20TransferEvent.name
    }
}

private extension CDTransactionItem {
    func applyEvmUpdate(
        _ incoming: TransactionHistoryItem.Status,
        from container: KeyedDecodingContainer<TransactionHistoryItem.CodingKeys>
    ) throws -> Bool {
        guard
            try container.decode(String.self, forKey: .chainId) == chainId,
            try container.decode(String.self, forKey: .txHash).lowercased() == txHash?.lowercased() else {
            return false
        }

        let stored = TransactionHistoryItem.Status(rawValue: status) ?? .pending
        let incomingNonce = try container.decodeIfPresent(String.self, forKey: .nonce)

        if isERC20Transfer {
            guard
                try container.decode(CallCodingPath.self, forKey: .callPath).isERC20Transfer,
                incoming != .pending || incomingNonce != nil else {
                return false
            }

            let payer = try container.decode(String.self, forKey: .sender)
            let payee = try container.decode(String.self, forKey: .receiver)
            let asset = try container.decode(UInt32.self, forKey: .assetId)

            // Credited amounts may differ from the request. Compare only the transfer identity.
            guard
                payer.lowercased() == sender?.lowercased(),
                payee.lowercased() == receiver?.lowercased(),
                asset == UInt32(bitPattern: assetId) else {
                // A nonce identifies a local draft. Legacy drafts lack both nonce and transaction index.
                guard nonce == nil, let txIndex else { return false }

                guard incoming == .pending else {
                    return try stored == .pending && incoming == .success &&
                        payer.lowercased() == receiver?.lowercased() && payer.lowercased() != sender?.lowercased() &&
                        container.decodeIfPresent(UInt16.self, forKey: .txIndex) == txIndex.uint16Value
                }

                // Correct the payment identity while retaining any execution evidence or failure.
                guard blockNumber != nil || stored == .failed else { return true }
                sender = payer
                receiver = payee
                assetId = Int32(bitPattern: asset)
                amountInPlank = try container.decodeIfPresent(String.self, forKey: .amountInPlank)
                nonce = incomingNonce
                if stored == .success {
                    status = incoming.rawValue
                }

                return false
            }
        }

        let incomingBlock = try container.decodeIfPresent(UInt64.self, forKey: .blockNumber)

        if TransactionHistoryStatusRank.isDowngrade(from: stored, to: incoming) ||
            (incoming == .pending && blockNumber != nil && incomingBlock == nil) {
            if nonce == nil {
                nonce = incomingNonce
            }

            return false
        }

        return true
    }

    func populateResult(from container: KeyedDecodingContainer<TransactionHistoryItem.CodingKeys>) throws {
        timestamp = try container.decode(Int64.self, forKey: .timestamp)

        // A receipt can establish the fee without a block number or confirmed token delivery.
        let isTokenDraft = source == TransactionHistoryItemSource.evmAsset.rawValue &&
            status == TransactionHistoryItem.Status.pending.rawValue && isERC20Transfer

        if let fee = try container.decodeIfPresent(String.self, forKey: .fee), !isTokenDraft || self.fee == nil {
            self.fee = fee
        }

        if let number = try container.decodeIfPresent(UInt64.self, forKey: .blockNumber) {
            blockNumber = NSNumber(value: number)
        } else {
            blockNumber = nil
        }

        if let index = try container.decodeIfPresent(Int16.self, forKey: .txIndex) {
            txIndex = NSNumber(value: index)
        } else {
            txIndex = nil
        }
    }
}
