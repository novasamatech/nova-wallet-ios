import Foundation

enum SwapHistoryDisplayStatus: Equatable {
    case pending
    case onHold
    case completed
    case failed
    case refunded
    case expired
    case resultUnknown
    case statusUnavailable
}

enum SwapHistoryStatusGroup: CaseIterable {
    case pending
    case completed
    case failedAndRefunded
}

enum SwapHistoryRouteGroup: CaseIterable {
    case onChain
    case changeNow
}

extension SwapHistoryRecord {
    static let resultUnknownDelay: TimeInterval = 60 * 60

    var routeGroup: SwapHistoryRouteGroup {
        routeKind == .onChain ? .onChain : .changeNow
    }

    func displayStatus(at date: Date) -> SwapHistoryDisplayStatus {
        switch status {
        case .completed:
            return .completed
        case .failed:
            return .failed
        case .refunded:
            return .refunded
        case .expired:
            return .expired
        case .unknownResult:
            return .resultUnknown
        case .pending, .onHold:
            return nonFinalDisplayStatus(at: date)
        }
    }

    var displayTxHash: SwapHistoryTxHash? {
        guard let order else {
            return txHashes.last { $0.kind != nil }
        }

        return order.depositTxHash.map { SwapHistoryTxHash(chainId: order.payAsset.chainId, hash: $0) }
    }

    func receivedAmount(precision: UInt16) -> Balance? {
        guard let order else {
            return amountOutActual
        }

        return order.tracked.receiveActual?.balance(precision: precision, rounding: .floor) ?? amountOutActual
    }

    func isRunningExchange(at date: Date) -> Bool {
        guard routeGroup == .changeNow, order?.orderKey != nil else {
            return false
        }

        switch displayStatus(at: date) {
        case .pending, .onHold:
            return true
        case .completed, .failed, .refunded, .expired, .resultUnknown, .statusUnavailable:
            return false
        }
    }
}

extension SwapHistoryDisplayStatus {
    var group: SwapHistoryStatusGroup {
        switch self {
        case .pending, .onHold, .resultUnknown, .statusUnavailable:
            return .pending
        case .completed:
            return .completed
        case .failed, .refunded, .expired:
            return .failedAndRefunded
        }
    }
}

struct SwapHistoryPrices {
    let currencyId: Int
    let calculators: [AssetModel.PriceId: TokenPriceCalculator]

    func price(for chainAsset: ChainAsset, at date: Date) -> PriceData? {
        let timestamp = date.timeIntervalSince1970

        guard
            let priceId = chainAsset.asset.priceId,
            let calculator = calculators[priceId],
            calculator.history.currencyId == currencyId,
            let last = calculator.history.items.last,
            timestamp >= 0,
            timestamp - TimeInterval(last.startedAt) < TimeInterval.secondsInDay,
            let value = calculator.calculatePrice(for: UInt64(timestamp)),
            value > 0 else {
            return nil
        }

        return .amount(value, identifier: priceId, currencyId: currencyId)
    }
}

struct SwapHistoryFilter: Equatable {
    var statuses: Set<SwapHistoryStatusGroup>
    var routes: Set<SwapHistoryRouteGroup>

    static let all = SwapHistoryFilter(
        statuses: Set(SwapHistoryStatusGroup.allCases),
        routes: Set(SwapHistoryRouteGroup.allCases)
    )

    var isAll: Bool { self == .all }

    func matches(_ record: SwapHistoryRecord, at date: Date) -> Bool {
        statuses.contains(record.displayStatus(at: date).group) && routes.contains(record.routeGroup)
    }
}

private extension SwapHistoryRecord {
    var resultUnknownDate: Date? {
        guard order == nil, status == .pending else {
            return nil
        }

        return createdAt.addingTimeInterval(Self.resultUnknownDelay)
    }

    func nonFinalDisplayStatus(at date: Date) -> SwapHistoryDisplayStatus {
        if order?.isDepositProvenAbsent == true {
            return .failed
        }

        if order?.tracked.isStatusUnavailable == true {
            return .statusUnavailable
        }

        if status == .onHold {
            return .onHold
        }

        if let order, order.orderKey == nil {
            return .statusUnavailable
        }

        let isStale = resultUnknownDate.map { date >= $0 } ?? false

        return isStale ? .resultUnknown : .pending
    }
}
