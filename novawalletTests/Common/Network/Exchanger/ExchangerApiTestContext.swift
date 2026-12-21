import XCTest
import Cuckoo
import Keystore_iOS
import NovaAuth
import Operation_iOS
@testable import novawallet

enum ExchangerApiReply {
    case answer(status: Int, body: String, headers: [String: String])
    case failure(Error)

    static func success(_ body: String, cacheControl: String = "no-store") -> ExchangerApiReply {
        .answer(status: 200, body: body, headers: ["Cache-Control": cacheControl, "X-Request-ID": "req-test"])
    }

    static func envelope(_ status: Int, _ code: String) -> ExchangerApiReply {
        .answer(status: status, body: #"{"error":{"code":"\#(code)","message":"…"}}"#, headers: [:])
    }
}

final class ExchangerApiTestContext {
    let authClient = MockNovaAuthClientProtocol()
    let provider = MockNovaAuthProvidingProtocol()
    let keystore = InMemoryKeychain()
    var replies: [ExchangerApiReply] = []
    var onSend: (() -> Void)?
    private(set) var sentRequests: [NovaAuthRequest] = []

    var sentPaths: [String] { sentRequests.map(\.path) }

    init() throws {
        let context = try NovaAuthContext(origin: NovaAuthOrigin("https://exchanger.test"), generation: 0)
        let endpoint = NovaAuthEndpoint(context: context, client: authClient)

        stub(provider) { stub in
            when(stub.createEndpointWrapper()).then { CompoundOperationWrapper.createWithResult(endpoint) }
        }

        stub(authClient) { stub in
            when(stub.createResponseWrapper(for: any(), beforeSend: any())).then { [weak self] request, beforeSend in
                do {
                    try beforeSend()
                } catch {
                    return .createWithError(error)
                }

                return self?.reply(to: request) ?? .createWithError(NovaAuthError.cancelled)
            }
        }
    }

    func createClient(simulation: ExchangerSimulating? = nil) -> ExchangerApiClient {
        ExchangerApiClient(
            provider: provider,
            keystore: keystore,
            settings: InMemorySettingsManager(),
            operationQueue: OperationQueue(),
            timeProvider: { 0 },
            logger: Logger.shared,
            simulation: simulation
        )
    }

    func run<T>(_ wrapper: CompoundOperationWrapper<T>) throws -> T {
        OperationQueue().addOperations(wrapper.allOperations, waitUntilFinished: true)

        return try wrapper.targetOperation.extractNoCancellableResultData()
    }

    func runError<T>(_ wrapper: CompoundOperationWrapper<T>) -> ExchangerApiError? {
        do {
            _ = try run(wrapper)
            return nil
        } catch {
            return error as? ExchangerApiError
        }
    }

    private func reply(to request: NovaAuthRequest) -> CompoundOperationWrapper<NovaAuthResponse> {
        sentRequests.append(request)
        onSend?()

        guard !replies.isEmpty else {
            return .createWithError(NovaAuthError.transport(.notConnectedToInternet))
        }

        switch replies.removeFirst() {
        case let .answer(status, body, headers):
            let url = URL(string: "https://exchanger.test")!
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
            return .createWithResult(NovaAuthResponse(response: response, body: Data(body.utf8)))
        case let .failure(error):
            return .createWithError(error)
        }
    }
}

enum ExchangerApiExamples {
    static let assets = """
    {"assets":[{"chainId":"68d56f15f85d3136970ec16946040bc1752654e906147f7e43e9d539d7c3de2f",\
    "assetId":1,"send":true,"receive":true}]}
    """

    static let quote = """
    {"kind":"quote","payAmount":"100","receiveAmount":"0.0421139",\
    "limits":{"minPayAmount":"0.2877999","maxPayAmount":null},\
    "networkFees":{"deposit":"0.0017","withdrawal":"0.00006"},\
    "durationMinutes":{"min":10,"max":60},"warning":null}
    """

    static let orderKey = "k1_syntheticOrderKey0000A"

    static let createdOrder = """
    {"orderId":"0123456789abcd","orderKey":"\(orderKey)","state":"awaiting_deposit","pollAfterSeconds":30,\
    "depositAddress":"14Sy…","payAmount":"100","receiveAmount":"0.0421139",\
    "payoutAddress":"0x…","refundAddress":"14Gj…"}
    """

    static let orderState = """
    {"orderId":"0123456789abcd","state":"confirming","pollAfterSeconds":15,\
    "payAmount":{"expected":"100","actual":"100"},\
    "receiveAmount":{"expected":"0.0421139","actual":null},\
    "depositAddress":"14Sy…","payoutAddress":"0x…","refundAddress":"14Gj…",\
    "depositTxHash":"0x…","payoutTxHash":null,\
    "refund":{"amount":null,"txHash":null},\
    "createdAt":"2026-11-13T12:58:14.441Z","updatedAt":"2026-11-13T12:59:02.100Z"}
    """

    static let usdt = createChainAsset(
        chainId: "68d56f15f85d3136970ec16946040bc1752654e906147f7e43e9d539d7c3de2f",
        assetId: 1,
        precision: 6
    )

    static let eth = createChainAsset(chainId: "eip155:1", assetId: 0, precision: 18)

    static let quoteRequest = ExchangerQuoteRequest(payAsset: usdt, receiveAsset: eth, requested: .pay(100_000_000))

    static let orderRequest = ExchangerOrderRequest(
        payAsset: usdt,
        receiveAsset: eth,
        payAmount: 100_000_000,
        payoutAddress: "0x…",
        refundAddress: "14Gj…"
    )

    static func createChainAsset(chainId: ChainModel.Id, assetId: AssetModel.Id, precision: UInt16) -> ChainAsset {
        let asset = ChainModelGenerator.generateAssetWithId(assetId, assetPresicion: precision)
        let chain = ChainModelGenerator.generateChain(assets: [asset], defaultChainId: chainId, addressPrefix: 0)

        return ChainAsset(chain: chain, asset: asset)
    }
}
