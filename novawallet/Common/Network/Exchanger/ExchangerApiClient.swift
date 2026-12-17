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
            path: "/region-check",
            intent: intent,
            sendMark: sendMark
        ) { response in
            try ExchangerApi.decode(ExchangerApi.RegionCheck.self, from: response).available
        }

        let answerOperation = ClosureOperation<ExchangerRegionAnswer> {
            do {
                return try checkWrapper.targetOperation.extractNoCancellableResultData() ? .available : .refused
            } catch ExchangerApiError.regionRefused {
                return .refused
            } catch {
                return .inconclusive
            }
        }

        answerOperation.addDependency(checkWrapper.targetOperation)

        return checkWrapper.insertingTail(operation: answerOperation)
    }

    func createAssetsWrapper(intent: NovaAuthDemandIntent) -> CompoundOperationWrapper<ExchangerAssetList> {
        createWrapper(.assets, path: "/assets", intent: intent) { [timeProvider, logger] response in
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

        return createWrapper(.quote, path: "/quotes", body: body, sendMark: sendMark) { response in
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
        return createWrapper(.order, path: "/orders", body: body, sendMark: sendMark) { response in
            try ExchangerCreatedOrder(
                order: ExchangerApi.decode(ExchangerApi.CreatedOrder.self, from: response),
                sentPayAmount: sentPayAmount,
                receivePrecision: request.receiveAsset.asset.precision
            )
        }
    }

    func createOrderStatusWrapper(
        orderId: String,
        intent: NovaAuthDemandIntent
    ) -> CompoundOperationWrapper<ExchangerOrderStatus> {
        guard ExchangerApi.isValidOrderId(orderId) else {
            return .createWithError(ExchangerApiError.invalidRequest)
        }

        return createWrapper(.orderStatus, path: "/orders/" + orderId, intent: intent) { response in
            try ExchangerApi.decode(ExchangerOrderStatus.self, from: response)
        }
    }
}

final class ExchangerSendMark {
    private static let mutex = NSLock()
    private static var nextNumber: UInt64 = 0

    private var sent = false
    private var number: UInt64

    init() {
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
    func createWrapper<T>(
        _ route: ExchangerApiRoute,
        path: String,
        body: Data? = nil,
        intent: NovaAuthDemandIntent = .userDriven,
        sendMark: ExchangerSendMark = ExchangerSendMark(),
        decode: @escaping (NovaAuthResponse) throws -> T
    ) -> CompoundOperationWrapper<T> {
        let responseWrapper = createResponseWrapper(route, path: path, body: body, intent: intent, sendMark: sendMark)

        let mapOperation = ClosureOperation<T> { [logger] in
            let response: NovaAuthResponse

            do {
                response = try responseWrapper.targetOperation.extractNoCancellableResultData()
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
                return try decode(response)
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
        path: String,
        body: Data?,
        intent: NovaAuthDemandIntent,
        sendMark: ExchangerSendMark
    ) -> CompoundOperationWrapper<NovaAuthResponse> {
        let endpointWrapper = provider.createEndpointWrapper()

        let responseWrapper = OperationCombiningService<NovaAuthResponse>.compoundNonOptionalWrapper(
            operationQueue: operationQueue
        ) { [simulation] in
            let endpoint = try endpointWrapper.targetOperation.extractNoCancellableResultData()
            let simulationHeaders = simulation?.headers(for: route) ?? [:]
            let request = try NovaAuthRequest(
                context: endpoint.context,
                method: body != nil ? .post : .get,
                path: "/v1/exchanger-a" + path,
                queryItems: [],
                body: body,
                contentType: body != nil ? HttpContentType.json.rawValue : nil,
                intent: intent,
                headers: simulationHeaders
            )

            let sendWrapper = endpoint.client.createResponseWrapper(for: request) {
                sendMark.markSent()
            }

            guard let simulation, !simulationHeaders.isEmpty else {
                return sendWrapper
            }

            let checkOperation = ClosureOperation<NovaAuthResponse> {
                let response = try sendWrapper.targetOperation.extractNoCancellableResultData()
                try simulation.check(response, for: route)
                return response
            }

            checkOperation.addDependency(sendWrapper.targetOperation)

            return sendWrapper.insertingTail(operation: checkOperation)
        }

        responseWrapper.addDependency(wrapper: endpointWrapper)

        return responseWrapper.insertingHead(operations: endpointWrapper.allOperations)
    }
}
