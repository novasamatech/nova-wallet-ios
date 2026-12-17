import Foundation
import NovaAuth

extension ExchangerApi {
    static func encode<T: Encodable>(_ body: T) throws -> Data {
        let data = try JSONEncoder().encode(body)

        guard data.count <= Constants.maxBodySize else {
            throw ExchangerApiError.invalidRequest
        }

        return data
    }

    static func decode<T: Decodable>(_ type: T.Type, from response: NovaAuthResponse) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { try decodeTimestamp($0) }

        return try decoder.decode(type, from: response.body)
    }

    static func isValidOrderId(_ orderId: String) -> Bool {
        Constants.orderIdLength.contains(orderId.utf8.count) &&
            orderId.utf8.allSatisfy { (48 ... 57).contains($0) || (97 ... 122).contains($0) }
    }
}

extension ExchangerApi.QuoteRequest {
    init(request: ExchangerQuoteRequest) throws {
        from = ExchangerApi.AssetRef(chainAssetId: request.payAsset.chainAssetId)
        to = ExchangerApi.AssetRef(chainAssetId: request.receiveAsset.chainAssetId)

        switch request.requested {
        case let .pay(amount):
            payAmount = try ExchangerAmountFormatter.requestAmount(
                for: amount,
                precision: request.payAsset.asset.precision
            )
            receiveAmount = nil
        case let .receive(amount):
            payAmount = nil
            receiveAmount = try ExchangerAmountFormatter.requestAmount(
                for: amount,
                precision: request.receiveAsset.asset.precision
            )
        }
    }
}

extension ExchangerApi.OrderRequest {
    init(request: ExchangerOrderRequest, payAmount: ExchangerAmount) {
        from = ExchangerApi.AssetRef(chainAssetId: request.payAsset.chainAssetId)
        to = ExchangerApi.AssetRef(chainAssetId: request.receiveAsset.chainAssetId)
        self.payAmount = payAmount
        payoutAddress = request.payoutAddress
        refundAddress = request.refundAddress
    }
}

private extension ExchangerApi {
    enum Constants {
        static let maxBodySize = 2048
        static let orderIdLength = 14 ... 24
    }

    static func decodeTimestamp(_ decoder: Decoder) throws -> Date {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        if let date = formatter.date(from: text) {
            return date
        }

        formatter.formatOptions = [.withInternetDateTime]

        guard let date = formatter.date(from: text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid timestamp")
        }

        return date
    }
}
