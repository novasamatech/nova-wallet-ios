import Foundation

enum ExchangerRegionAnswer: Equatable {
    case available
    case refused
    case inconclusive
}

struct ExchangerListedAsset: Hashable {
    let chainAssetId: ChainAssetId
    let canSend: Bool
    let canReceive: Bool
}

struct ExchangerAssetList: Equatable {
    let assets: [ExchangerListedAsset]
    let freshUntil: TimeInterval
}

extension ExchangerAssetList {
    init(list: ExchangerApi.AssetList, directives: HTTPCacheDirectives, receivedAt: TimeInterval) {
        assets = list.assets.map { entry in
            ExchangerListedAsset(
                chainAssetId: ChainAssetId(chainId: entry.chainId, assetId: entry.assetId),
                canSend: entry.send,
                canReceive: entry.receive
            )
        }

        switch directives {
        case let .reusable(lifetime):
            freshUntil = receivedAt + lifetime
        case .notStorable:
            freshUntil = receivedAt
        }
    }
}

enum ExchangerApi {
    struct AssetRef: Encodable {
        let chainId: ChainModel.Id
        let assetId: AssetModel.Id

        init(chainAssetId: ChainAssetId) {
            chainId = chainAssetId.chainId
            assetId = chainAssetId.assetId
        }
    }

    struct RegionCheck: Decodable {
        let available: Bool
    }

    struct AssetList: Decodable {
        let assets: [AssetEntry]
        let skippedCount: Int

        private enum CodingKeys: String, CodingKey {
            case assets
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let rows = try container.decode([LossyAssetEntry].self, forKey: .assets)

            assets = rows.compactMap(\.entry)
            skippedCount = rows.count - assets.count
        }
    }

    struct AssetEntry: Decodable {
        let chainId: ChainModel.Id
        let assetId: AssetModel.Id
        let send: Bool
        let receive: Bool
    }

    private struct LossyAssetEntry: Decodable {
        let entry: AssetEntry?

        init(from decoder: Decoder) throws {
            entry = try? AssetEntry(from: decoder)
        }
    }

    struct QuoteRequest: Encodable {
        let from: AssetRef
        // swiftlint:disable:next identifier_name
        let to: AssetRef
        let payAmount: ExchangerAmount?
        let receiveAmount: ExchangerAmount?
    }

    enum QuoteAnswer: Decodable {
        case quote(Quote)
        case outOfRange(OutOfRange)

        private enum CodingKeys: String, CodingKey {
            case kind
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let kind = try container.decode(String.self, forKey: .kind)

            switch kind {
            case "quote":
                self = .quote(try Quote(from: decoder))
            case "out_of_range":
                self = .outOfRange(try OutOfRange(from: decoder))
            default:
                throw DecodingError.dataCorruptedError(
                    forKey: .kind,
                    in: container,
                    debugDescription: "Unknown quote kind"
                )
            }
        }
    }

    struct Quote: Decodable {
        let payAmount: ExchangerAmount
        let receiveAmount: ExchangerAmount
        let limits: Limits
        let durationMinutes: Duration?
        let warning: String?
    }

    struct Limits: Decodable {
        let minPayAmount: ExchangerAmount
        let maxPayAmount: ExchangerAmount?
    }

    struct Duration: Decodable, Equatable {
        let min: Int
        let max: Int
    }

    struct OutOfRange: Decodable {
        let reason: ExchangerRangeReason
        let limits: Limits
    }

    struct OrderRequest: Encodable {
        let from: AssetRef
        // swiftlint:disable:next identifier_name
        let to: AssetRef
        let payAmount: ExchangerAmount
        let payoutAddress: AccountAddress
        let refundAddress: AccountAddress
    }

    struct CreatedOrder: Decodable {
        let orderId: String
        let state: ExchangerOrderState
        let pollAfterSeconds: Int
        let depositAddress: String
        let payAmount: ExchangerAmount
        let receiveAmount: ExchangerAmount
        let payoutAddress: String
        let refundAddress: String
    }
}
