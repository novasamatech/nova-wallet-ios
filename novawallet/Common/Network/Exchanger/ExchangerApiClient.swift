import Foundation
import NovaAuth
import Operation_iOS

protocol ExchangerApiClientProtocol: AnyObject {
    func createRegionCheckWrapper(
        intent: NovaAuthDemandIntent,
        sendMark: ExchangerSendMark
    ) -> CompoundOperationWrapper<ExchangerRegionAnswer>
    func createAssetsWrapper(intent: NovaAuthDemandIntent) -> CompoundOperationWrapper<ExchangerAssetList>
    func createQuoteWrapper(
        for request: ExchangerQuoteRequest,
        sendMark: ExchangerSendMark
    ) -> CompoundOperationWrapper<ExchangerQuoteAnswer>
    func createOrderWrapper(
        for request: ExchangerOrderRequest,
        sendMark: ExchangerSendMark
    ) -> CompoundOperationWrapper<ExchangerCreatedOrder>
    func createOrderStatusWrapper(
        orderId: String,
        orderKey: ExchangerOrderKey?,
        intent: NovaAuthDemandIntent
    ) -> CompoundOperationWrapper<ExchangerOrderStatus>
}

final class ExchangerApiClient {
    static let shared = ExchangerApiClient(
        provider: NovaAuthFacade.shared,
        operationQueue: OperationManagerFacade.sharedDefaultQueue,
        timeProvider: MonotonicClock.now,
        logger: Logger.shared
    )

    private let provider: NovaAuthProvidingProtocol
    private let operationQueue: OperationQueue
    private let simulation: ExchangerSimulating?
    private let timeProvider: () -> TimeInterval
    private let logger: LoggerProtocol

    init(
        provider: NovaAuthProvidingProtocol,
        operationQueue: OperationQueue,
        timeProvider: @escaping () -> TimeInterval,
        logger: LoggerProtocol,
        simulation: ExchangerSimulating? = ExchangerSimulation.current
    ) {
        self.provider = provider
        self.operationQueue = operationQueue
        self.simulation = simulation
        self.timeProvider = timeProvider
        self.logger = logger
    }
}

extension ExchangerApiClient: ExchangerApiClientProtocol {
    func createRegionCheckWrapper(
        intent: NovaAuthDemandIntent,
        sendMark: ExchangerSendMark = ExchangerSendMark()
    ) -> CompoundOperationWrapper<ExchangerRegionAnswer> {
        let checkWrapper = createWrapper(
            .regionCheck,
            intent: intent,
            sendMark: sendMark
        ) { response, _ in
            try ExchangerApi.decode(ExchangerApi.RegionCheck.self, from: response).available
        }

        let answerOperation = ClosureOperation<ExchangerRegionAnswer> {
            do {
                return try checkWrapper.targetOperation.extractNoCancellableResultData() ? .available : .refused
            } catch ExchangerApiError.regionRefused {
                return .refused
            }
        }

        answerOperation.addDependency(checkWrapper.targetOperation)

        return checkWrapper.insertingTail(operation: answerOperation)
    }

    func createAssetsWrapper(intent: NovaAuthDemandIntent) -> CompoundOperationWrapper<ExchangerAssetList> {
        createWrapper(.assets, intent: intent) { [timeProvider, logger] response, _ in
            let list = try ExchangerApi.decode(ExchangerApi.AssetList.self, from: response)

            if list.skippedCount > 0 {
                logger.warning("Exchanger assets: \(list.skippedCount) rows skipped")
            }

            return ExchangerAssetList(
                list: list,
                directives: HTTPCacheDirectives(response: response.response),
                receivedAt: timeProvider()
            )
        }
    }

    func createQuoteWrapper(
        for request: ExchangerQuoteRequest,
        sendMark: ExchangerSendMark = ExchangerSendMark()
    ) -> CompoundOperationWrapper<ExchangerQuoteAnswer> {
        let body: Data

        do {
            body = try ExchangerApi.encode(ExchangerApi.QuoteRequest(request: request))
        } catch {
            return .createWithError(error)
        }

        return createWrapper(.quote, body: body, sendMark: sendMark) { response, _ in
            try ExchangerQuoteAnswer(
                answer: ExchangerApi.decode(ExchangerApi.QuoteAnswer.self, from: response),
                request: request
            )
        }
    }

    func createOrderWrapper(
        for request: ExchangerOrderRequest,
        sendMark: ExchangerSendMark = ExchangerSendMark()
    ) -> CompoundOperationWrapper<ExchangerCreatedOrder> {
        let sentPayAmount: ExchangerAmount
        let body: Data

        do {
            sentPayAmount = try ExchangerAmountFormatter.requestAmount(
                for: request.payAmount,
                precision: request.payAsset.asset.precision
            )

            body = try ExchangerApi.encode(ExchangerApi.OrderRequest(request: request, payAmount: sentPayAmount))
        } catch {
            return .createWithError(error)
        }

        // Order creation is not idempotent: this request is sent once and never retried here.
        return createWrapper(.order, body: body, sendMark: sendMark) { response, origin in
            try ExchangerCreatedOrder(
                order: ExchangerApi.decode(ExchangerApi.CreatedOrder.self, from: response),
                origin: origin.value,
                sentPayAmount: sentPayAmount,
                receivePrecision: request.receiveAsset.asset.precision
            )
        }
    }

    func createOrderStatusWrapper(
        orderId: String,
        orderKey: ExchangerOrderKey?,
        intent: NovaAuthDemandIntent
    ) -> CompoundOperationWrapper<ExchangerOrderStatus> {
        guard ExchangerApi.isValidOrderId(orderId) else {
            return .createWithError(ExchangerApiError.invalidRequest)
        }

        guard let orderKey else {
            return .createWithError(ExchangerApiError.orderNotFound)
        }

        return createWrapper(.orderStatus, order: (orderId, orderKey), intent: intent) { response, _ in
            try ExchangerApi.decode(ExchangerOrderStatus.self, from: response)
        }
    }
}

final class ExchangerSendMark {
    private static let mutex = NSLock()
    private static var nextNumber: UInt64 = 0

    fileprivate let validateSend: (() throws -> Void)?
    private var sent = false
    private var number: UInt64

    init(validateSend: (() throws -> Void)? = nil) {
        self.validateSend = validateSend

        // Unsent, inconclusive checks still need an ordering relative to later answers.
        Self.mutex.lock()
        defer { Self.mutex.unlock() }

        Self.nextNumber += 1
        number = Self.nextNumber
    }

    var isSent: Bool {
        Self.mutex.lock()
        defer { Self.mutex.unlock() }

        return sent
    }

    var requestNumber: UInt64 {
        Self.mutex.lock()
        defer { Self.mutex.unlock() }

        return number
    }

    func markSent() {
        Self.mutex.lock()
        defer { Self.mutex.unlock() }

        Self.nextNumber += 1
        number = Self.nextNumber
        sent = true
    }
}

private extension ExchangerApiClient {
    typealias StatusRequest = (id: String, key: ExchangerOrderKey)

    struct SendRefusal: Error {
        let underlying: Error
    }

    func createWrapper<T>(
        _ route: ExchangerApiRoute,
        order: StatusRequest? = nil,
        body: Data? = nil,
        intent: NovaAuthDemandIntent = .userDriven,
        sendMark: ExchangerSendMark = ExchangerSendMark(),
        decode: @escaping (NovaAuthResponse, NovaAuthOrigin) throws -> T
    ) -> CompoundOperationWrapper<T> {
        let responseWrapper = createResponseWrapper(
            route,
            order: order,
            body: body,
            intent: intent,
            sendMark: sendMark
        )

        let mapOperation = ClosureOperation<T> { [logger] in
            let response: NovaAuthResponse
            let origin: NovaAuthOrigin

            do {
                (response, origin) = try responseWrapper.targetOperation.extractNoCancellableResultData()
            } catch let refusal as SendRefusal {
                throw refusal.underlying
            } catch {
                throw ExchangerApiResponseGrader.map(error, route: route, wasSent: sendMark.isSent)
            }

            guard (200 ..< 300).contains(response.response.statusCode) else {
                let server = response.serverError
                let requestId = server.requestID ?? "-"
                logger.warning("Exchanger \(route): \(server.statusCode) \(server.code ?? "-") \(requestId)")

                throw ExchangerApiResponseGrader.grade(
                    status: server.statusCode,
                    code: server.code,
                    retryAfter: server.retryAfter,
                    route: route
                )
            }

            do {
                return try decode(response, origin)
            } catch {
                logger.error("Exchanger \(route): answer breaks the contract \(response.requestID ?? "-")")
                throw route == .order ? ExchangerApiError.orderMayExist : ExchangerApiError.contractMismatch
            }
        }

        mapOperation.addDependency(responseWrapper.targetOperation)

        return responseWrapper.insertingTail(operation: mapOperation)
    }

    func createResponseWrapper(
        _ route: ExchangerApiRoute,
        order: StatusRequest?,
        body: Data?,
        intent: NovaAuthDemandIntent,
        sendMark: ExchangerSendMark
    ) -> CompoundOperationWrapper<(NovaAuthResponse, NovaAuthOrigin)> {
        let endpointWrapper = provider.createEndpointWrapper()

        let responseWrapper = OperationCombiningService<(NovaAuthResponse, NovaAuthOrigin)>.compoundNonOptionalWrapper(
            operationQueue: operationQueue
        ) { [simulation] in
            let endpoint = try endpointWrapper.targetOperation.extractNoCancellableResultData()
            let simulationHeaders = simulation?.headers(for: route) ?? [:]
            var headers = simulationHeaders
            var path = route.path

            if route == .orderStatus {
                guard let order, order.key.origin == endpoint.context.origin.value else {
                    throw ExchangerApiError.orderNotFound
                }

                path += "/" + order.id
                headers["X-Order-Key"] = order.key.value
            }

            let request = try NovaAuthRequest(
                context: endpoint.context,
                method: body != nil ? .post : .get,
                path: "/v1/exchanger-a" + path,
                queryItems: [],
                body: body,
                contentType: body != nil ? HttpContentType.json.rawValue : nil,
                intent: intent,
                headers: headers
            )

            let sendWrapper = endpoint.client.createResponseWrapper(for: request) {
                do {
                    try sendMark.validateSend?()
                } catch {
                    throw SendRefusal(underlying: error)
                }

                sendMark.markSent()
            }

            return sendWrapper.mapped { response in
                if !simulationHeaders.isEmpty {
                    try simulation?.check(response, for: route)
                }

                return (response, endpoint.context.origin)
            }
        }

        responseWrapper.addDependency(wrapper: endpointWrapper)

        return responseWrapper.insertingHead(operations: endpointWrapper.allOperations)
    }
}

private extension ExchangerApiRoute {
    var path: String {
        switch self {
        case .regionCheck: "/region-check"
        case .assets: "/assets"
        case .quote: "/quotes"
        case .order, .orderStatus: "/orders"
        }
    }
}
