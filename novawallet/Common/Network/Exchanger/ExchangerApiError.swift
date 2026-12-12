import Foundation
import NovaAuth

enum ExchangerApiRoute {
    case regionCheck
    case assets
    case quote
    case order
    case orderStatus

    var isRegionGated: Bool {
        switch self {
        case .regionCheck, .quote, .order:
            return true
        case .assets, .orderStatus:
            return false
        }
    }
}

enum ExchangerApiError: Error, Equatable {
    case regionRefused
    case pairUnavailable
    case amountOutOfRange
    case invalidRequest
    case invalidAddress
    case notCreated
    case serviceUnavailable
    case rateLimited(retryAfter: TimeInterval?)
    case orderMayExist
    case contractMismatch
    case orderNotFound
    case amountOffGrid
}

enum ExchangerApiResponseGrader {
    static func grade(
        status: Int,
        code: String?,
        retryAfter: TimeInterval?,
        route: ExchangerApiRoute
    ) -> ExchangerApiError {
        if status == 451, route.isRegionGated {
            return .regionRefused
        }

        if let error = gradeRouteAnswer(status: status, code: code, route: route) {
            return error
        }

        switch (status, code, route) {
        case (400, "invalid_request"?, _), (413, _, _):
            return .invalidRequest
        case (404, "route_not_found"?, _), (405, "http_error"?, _):
            return .contractMismatch
        case (_, _, .order):
            return .orderMayExist
        case (503, "rate_limited"?, _):
            return .rateLimited(retryAfter: nil)
        case (429, _, _):
            return .rateLimited(retryAfter: retryAfter)
        default:
            return .serviceUnavailable
        }
    }

    static func map(_ error: Error, route: ExchangerApiRoute, wasSent: Bool) -> ExchangerApiError {
        if let error = error as? ExchangerApiError {
            return error
        }

        guard route == .order else {
            if case let .cooldown(retryAfter) = error as? NovaAuthError {
                return .rateLimited(retryAfter: retryAfter)
            }

            return .serviceUnavailable
        }

        if case .authorizationDenied = error as? NovaAuthError {
            return .notCreated
        }

        return wasSent ? .orderMayExist : .notCreated
    }
}

private extension ExchangerApiResponseGrader {
    static func gradeRouteAnswer(status: Int, code: String?, route: ExchangerApiRoute) -> ExchangerApiError? {
        switch (status, code, route) {
        case (409, "pair_unavailable"?, .quote), (409, "pair_unavailable"?, .order):
            return .pairUnavailable
        case (409, "amount_out_of_range"?, .order):
            return .amountOutOfRange
        case (400, "invalid_address"?, .order):
            return .invalidAddress
        case (503, "client_address_unavailable"?, .order):
            return .notCreated
        case (404, "order_not_found"?, .orderStatus):
            return .orderNotFound
        case (404, "route_not_found"?, .orderStatus), (405, _, .orderStatus):
            return .serviceUnavailable
        default:
            return nil
        }
    }
}
