import Foundation

protocol AssetExchangeRouteBlockingError: Error {
    var blockingPriority: Int { get }
}

enum AssetExchangeRouteOutcome {
    case found(AssetExchangeRoute)
    case notFound(candidateErrors: [Error])

    var route: AssetExchangeRoute? {
        switch self {
        case let .found(route):
            route
        case .notFound:
            nil
        }
    }

    var blockingError: AssetExchangeRouteBlockingError? {
        switch self {
        case .found:
            nil
        case let .notFound(candidateErrors):
            candidateErrors
                .compactMap { $0 as? AssetExchangeRouteBlockingError }
                .max { $0.blockingPriority < $1.blockingPriority }
        }
    }
}
