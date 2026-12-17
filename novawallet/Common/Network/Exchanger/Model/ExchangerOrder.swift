import Foundation

enum ExchangerOrderState: Equatable {
    case awaitingDeposit
    case confirming
    case exchanging
    case onHold
    case unknown
    case completed
    case refunded
    case failed
    case expired
    case unrecognized(String)

    init(rawValue: String) {
        switch rawValue {
        case "awaiting_deposit": self = .awaitingDeposit
        case "confirming": self = .confirming
        case "exchanging": self = .exchanging
        case "on_hold": self = .onHold
        case "unknown": self = .unknown
        case "completed": self = .completed
        case "refunded": self = .refunded
        case "failed": self = .failed
        case "expired": self = .expired
        default: self = .unrecognized(rawValue)
        }
    }

    var isFinal: Bool {
        switch self {
        case .completed, .refunded, .failed, .expired:
            return true
        case .awaitingDeposit, .confirming, .exchanging, .onHold, .unknown, .unrecognized:
            return false
        }
    }
}

extension ExchangerOrderState: Decodable {
    init(from decoder: Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }
}

struct ExchangerCreatedOrder: Equatable {
    let orderId: String
    let state: ExchangerOrderState
    let pollAfterSeconds: Int
    let depositAddress: String
    let payAmount: ExchangerAmount
    let sentPayAmount: ExchangerAmount
    let receiveEstimate: Balance
    let payoutAddress: String
    let refundAddress: String
}

extension ExchangerCreatedOrder {
    init(order: ExchangerApi.CreatedOrder, sentPayAmount: ExchangerAmount, receivePrecision: UInt16) {
        orderId = order.orderId
        state = order.state
        pollAfterSeconds = order.pollAfterSeconds
        depositAddress = order.depositAddress
        payAmount = order.payAmount
        self.sentPayAmount = sentPayAmount
        receiveEstimate = order.receiveAmount.balance(precision: receivePrecision, rounding: .floor)
        payoutAddress = order.payoutAddress
        refundAddress = order.refundAddress
    }
}

struct ExchangerAmountPair: Decodable, Equatable {
    let expected: ExchangerAmount?
    let actual: ExchangerAmount?
}

struct ExchangerRefund: Decodable, Equatable {
    let amount: ExchangerAmount?
    let txHash: String?
}

struct ExchangerOrderStatus: Decodable, Equatable {
    let orderId: String
    let state: ExchangerOrderState
    let pollAfterSeconds: Int?
    let payAmount: ExchangerAmountPair
    let receiveAmount: ExchangerAmountPair
    let depositAddress: String?
    let payoutAddress: String?
    let refundAddress: String?
    let depositTxHash: String?
    let payoutTxHash: String?
    let refund: ExchangerRefund
    let createdAt: Date?
    let updatedAt: Date?
}

protocol ExchangerOrderIdRedacting: CustomStringConvertible, CustomDebugStringConvertible {
    var state: ExchangerOrderState { get }
}

extension ExchangerOrderIdRedacting {
    var description: String { "\(Self.self)(state: \(state))" }
    var debugDescription: String { description }
}

extension ExchangerCreatedOrder: ExchangerOrderIdRedacting {}
extension ExchangerOrderStatus: ExchangerOrderIdRedacting {}
extension ExchangerApi.CreatedOrder: ExchangerOrderIdRedacting {}
