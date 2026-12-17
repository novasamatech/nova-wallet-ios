import BigInt
@testable import novawallet
import Operation_iOS
import SubstrateSdk
import SwiftRLP
import XCTest

final class DAppEthereumTransactionTests: XCTestCase {
    private let automatic = EvmFeeModel(
        gasLimit: 21000,
        eip1559: .nova(baseFee: 10_000_000_000, nodeTip: 1_000_000_000)
    )

    func testBrowserAndWalletConnectUseTheSameSignedTerms() throws {
        for tip in ["0x0", "0x3b9aca00"] {
            let json = request([
                "type": .unsignedIntValue(2),
                "gasLimit": .stringValue("0x5208"),
                "maxFeePerGas": .stringValue("0x2cb417800"),
                "maxPriorityFeePerGas": .stringValue(tip)
            ])

            try checkDynamic(json, tip: tip)

            for method in [WalletConnectMethod.ethSignTransaction, .ethSendTransaction] {
                let operation = try WalletConnectSignModelFactory.createOperationData(
                    for: AccountGenerator.generateMetaAccount(),
                    chain: ChainModelGenerator.generateChain(assets: [], addressPrefix: 1),
                    params: .init([json]),
                    method: method
                )

                XCTAssertEqual(operation, json)
                try checkDynamic(operation, tip: tip)
            }
        }
    }

    func testAutomaticAndExplicitLegacy() throws {
        let automaticTx = try parse([:])
        let quote = try automaticTx.resolveFee(using: automatic)
        XCTAssertEqual(quote.reserve, automatic.reserve)

        let legacy = try parse(["gasPrice": .stringValue("0x28fa6ae00"), "gas": .stringValue("0x5208")])
        let price = try legacy.resolveFee(using: automatic).transactionPrice
        let details = try rendered(legacy.details(for: price))
        XCTAssertNil(details.maxFeePerGas)
        XCTAssertEqual(details.gasPrice?.stringValue, "0x28fa6ae00")
        let bytes = try signed(legacy, price: price)
        let fields = try XCTUnwrap(RLP.decode(bytes)?[0])
        XCTAssertEqual(fields.count, 9)
        XCTAssertEqual(BigUInt(try XCTUnwrap(fields[1]?.data)), 11_000_000_000)
        XCTAssertEqual(BigUInt(try XCTUnwrap(fields[2]?.data)), 21000)
    }

    func testLegacyEnvelopeUsesTheSameReferenceAsAnImplicitLegacyRequest() throws {
        let gasPrice = JSON.unsignedIntValue(17_000_000_000)
        let explicit = try parse(["type": .stringValue("0x0"), "gasPrice": gasPrice])
        let implicit = try parse(["gasPrice": gasPrice])
        let explicitQuote = try explicit.resolveFee(using: automatic)
        let implicitQuote = try implicit.resolveFee(using: automatic)

        XCTAssertEqual(explicitQuote.highFeeReference(comparedTo: automatic), automatic.fee)
        XCTAssertEqual(implicitQuote.highFeeReference(comparedTo: automatic), automatic.fee)
        XCTAssertEqual(
            try signed(explicit, price: explicitQuote.transactionPrice),
            try signed(implicit, price: implicitQuote.transactionPrice)
        )

        let low = try parse(["type": .unsignedIntValue(0), "gasPrice": .unsignedIntValue(9_000_000_000)])
        XCTAssertThrowsError(try low.resolveFee(using: automatic))
    }

    func testLegacyEnvelopeWithoutPricingUsesAutomaticExpectedPrice() throws {
        let transaction = try parse(["type": .unsignedIntValue(0)])
        let quote = try transaction.resolveFee(using: automatic)
        XCTAssertNil(quote.eip1559)
        XCTAssertEqual(quote.reserve, automatic.fee)
        let details = try rendered(transaction.details(for: quote.transactionPrice))
        XCTAssertEqual(details.type?.stringValue, "0x0")
        XCTAssertEqual(details.gasPrice?.stringValue, automatic.gasPrice.toHexString())
        XCTAssertNil(details.maxFeePerGas)

        let bytes = try signed(transaction, price: quote.transactionPrice)
        let fields = try XCTUnwrap(RLP.decode(bytes)?[0])
        XCTAssertEqual(fields.count, 9)
        XCTAssertEqual(BigUInt(try XCTUnwrap(fields[1]?.data)), automatic.gasPrice)
    }

    func testSubstrateDetailsStillRenderScaleBytesAsHex() throws {
        let wireframe = DAppOperationConfirmWireframe()
        let input = JSON.dictionaryValue(["bytes": .arrayValue([.stringValue("15")])])
        let output = try rendered(input, wireframe: wireframe)
        XCTAssertEqual(output.bytes?.stringValue, "0x0f")
    }

    func testRejectsUnsupportedAndInconsistentRequests() throws {
        let fields: [[String: JSON]] = [
            ["type": .unsignedIntValue(1)], ["chainId": .stringValue("0x2")],
            ["gas": .stringValue("0x1"), "gasLimit": .stringValue("0x2")],
            ["gasPrice": .null], ["gasPrice": .stringValue("0x0")],
            ["maxFeePerGas": .stringValue("0x1")], ["maxPriorityFeePerGas": .stringValue("0x0")],
            ["gasPrice": .stringValue("0x1"), "maxFeePerGas": .stringValue("0x1")],
            ["type": .unsignedIntValue(2), "gasPrice": .stringValue("0x1")],
            ["accessList": .arrayValue([.dictionaryValue([:])])], ["authorizationList": .arrayValue([])],
            ["maxFeePerGas": .stringValue("0x1"), "maxPriorityFeePerGas": .stringValue("0x2")]
        ]

        for field in fields {
            XCTAssertThrowsError(try parse(field))
        }

        let low: [String: JSON] = ["maxFeePerGas": .stringValue("0x1"), "maxPriorityFeePerGas": .stringValue("0x0")]
        XCTAssertThrowsError(try DAppEthereumTransaction(json: request(low), chainId: "0x1", forcesLegacy: true))
        let transaction = try parse(low)
        XCTAssertThrowsError(try transaction.resolveFee(using: automatic))
        XCTAssertThrowsError(try transaction.resolveFee(using: automatic.forcingLegacy()))
    }

    func testWarnsAtExactlyOneAndAHalfTimesEitherTotal() throws {
        let below = try parse(["gas": .unsignedIntValue(31499)]).resolveFee(using: automatic)
        XCTAssertNil(below.highFeeReference(comparedTo: automatic))
        let expected = try parse(["gasPrice": .unsignedIntValue(16_500_000_000)]).resolveFee(using: automatic)
        XCTAssertEqual(expected.highFeeReference(comparedTo: automatic), automatic.fee)

        let maximum = try parse([
            "maxFeePerGas": .unsignedIntValue(31_500_000_000),
            "maxPriorityFeePerGas": .unsignedIntValue(0)
        ]).resolveFee(using: automatic)
        XCTAssertEqual(maximum.highFeeReference(comparedTo: automatic), automatic.reserve)
    }
}

private extension DAppEthereumTransactionTests {
    func rendered(
        _ details: JSON,
        wireframe: DAppOperationConfirmWireframe = DAppOperationEvmConfirmWireframe()
    ) throws -> JSON {
        let factory = PrettyPrintedJSONOperationFactory(preprocessor: wireframe.detailsPreprocessor)
        let operation = factory.createProcessingOperation(for: details)
        withExtendedLifetime(factory) {
            operation.start()
        }

        let text = try operation.extractNoCancellableResultData()
        return try JSONDecoder().decode(JSON.self, from: Data(text.utf8))
    }

    func request(_ fields: [String: JSON]) -> JSON {
        var request = fields
        request["from"] = .stringValue("0x" + String(repeating: "ab", count: 20))
        request["to"] = .stringValue("0x" + String(repeating: "cd", count: 20))
        return .dictionaryValue(request)
    }

    func parse(_ fields: [String: JSON]) throws -> DAppEthereumTransaction {
        try DAppEthereumTransaction(json: request(fields), chainId: "0x1", forcesLegacy: false)
    }

    func signed(_ transaction: DAppEthereumTransaction, price: EvmTransactionPrice) throws -> Data {
        let builder = EvmTransactionBuilder(address: transaction.from, chainId: "0x1")
        return try transaction.builderClosure(builder)
            .usingPrice(price)
            .usingNonce(0)
            .signing { _ in Data(repeating: 1, count: 65) }
            .build()
    }

    func checkDynamic(_ json: JSON, tip: String) throws {
        let transaction = try DAppEthereumTransaction(json: json, chainId: "0x1", forcesLegacy: false)
        let quote = try transaction.resolveFee(using: automatic)
        let details = try rendered(transaction.details(for: quote.transactionPrice))
        XCTAssertEqual(details.maxPriorityFeePerGas?.stringValue, tip)
        XCTAssertEqual(details.maxFeePerGas?.stringValue, "0x2cb417800")
        XCTAssertEqual(quote.reserve, 252_000_000_000_000)
        XCTAssertNil(details.gasPrice)

        let bytes = try signed(transaction, price: quote.transactionPrice)
        XCTAssertEqual(bytes.first, 2)
        let fields = try XCTUnwrap(RLP.decode(Data(bytes.dropFirst()))?[0])
        XCTAssertEqual(fields.count, 12)
        XCTAssertEqual(details.accessList, .arrayValue([]))
        guard case .noItem = try XCTUnwrap(fields[8]).content else {
            return XCTFail("Expected an empty signed access list")
        }

        XCTAssertEqual(details.gas?.stringValue, BigUInt(try XCTUnwrap(fields[4]?.data)).toHexString())
        XCTAssertEqual(BigUInt(try XCTUnwrap(fields[2]?.data)), BigUInt.fromHexString(tip))
        XCTAssertEqual(BigUInt(try XCTUnwrap(fields[3]?.data)), 12_000_000_000)
        XCTAssertEqual(BigUInt(try XCTUnwrap(fields[4]?.data)), 21000)
    }
}
