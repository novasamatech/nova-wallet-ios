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

    func testParserAndWalletConnectPreserveDynamicTerms() throws {
        let cases: [(tip: String, accessList: JSON?, fee: BigUInt)] = [
            ("0x0", nil, 250_000_000_000_000),
            ("0x3b9aca00", nil, 275_000_000_000_000),
            // 10 gwei base + 3 gwei tip exceeds the 12 gwei cap.
            ("0xb2d05e00", .arrayValue([]), 300_000_000_000_000)
        ]

        for row in cases {
            var fields: [String: JSON] = [
                "type": .unsignedIntValue(2),
                "gasLimit": .stringValue("0x61a8"),
                "maxFeePerGas": .stringValue("0x2cb417800"),
                "maxPriorityFeePerGas": .stringValue(row.tip)
            ]
            fields["accessList"] = row.accessList
            let json = request(fields)

            for method in [WalletConnectMethod.ethSignTransaction, .ethSendTransaction] {
                let operation = try WalletConnectSignModelFactory.createOperationData(
                    for: AccountGenerator.generateMetaAccount(),
                    chain: ChainModelGenerator.generateChain(assets: [], addressPrefix: 1),
                    params: .init([json]),
                    method: method
                )

                XCTAssertEqual(operation, json, "\(method) with tip \(row.tip)")
            }

            try checkDynamic(json, tip: row.tip, expectedFee: row.fee)
        }
    }

    func testLegacyEnvelopeUsesTheSameReferenceAsAnImplicitLegacyRequest() throws {
        let gasPrice = JSON.stringValue("0x3f5476a00")
        let gas = JSON.stringValue("0x61a8")
        let explicit = try parse(["type": .stringValue("0x0"), "gasPrice": gasPrice, "gas": gas])
        let implicit = try parse(["gasPrice": gasPrice, "gas": gas])
        let explicitQuote = try explicit.resolveFee(using: automatic)
        let implicitQuote = try implicit.resolveFee(using: automatic)

        XCTAssertEqual(explicitQuote.highFeeReference(comparedTo: automatic), automatic.fee)
        XCTAssertEqual(implicitQuote.highFeeReference(comparedTo: automatic), automatic.fee)

        let details = try rendered(implicit.details(for: implicitQuote.transactionPrice))
        XCTAssertNil(details.maxFeePerGas)
        XCTAssertEqual(details.gasPrice, gasPrice)
        XCTAssertEqual(details.gas, gas)

        let bytes = try signed(implicit, price: implicitQuote.transactionPrice)
        XCTAssertEqual(try signed(explicit, price: explicitQuote.transactionPrice), bytes)
        let fields = try XCTUnwrap(RLP.decode(bytes)?[0])
        XCTAssertEqual(fields.count, 9)
        XCTAssertEqual(BigUInt(try XCTUnwrap(fields[1]?.data)), 17_000_000_000)
        XCTAssertEqual(BigUInt(try XCTUnwrap(fields[2]?.data)), 25_000)

        let low = try parse(["type": .unsignedIntValue(0), "gasPrice": .unsignedIntValue(9_000_000_000)])
        assertBadField("gasPrice", try low.resolveFee(using: automatic))
    }

    func testLegacyEnvelopeWithoutPricingUsesAutomaticExpectedPrice() throws {
        let untyped = try parse([:]).resolveFee(using: automatic)
        XCTAssertEqual(untyped.reserve, automatic.reserve)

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
        let cases: [(rejected: String, fields: [String: JSON])] = [
            ("type", ["type": .unsignedIntValue(1)]),
            ("chainId", ["chainId": .stringValue("0x2")]),
            ("gas", ["gas": .stringValue("0x1"), "gasLimit": .stringValue("0x2")]),
            ("input", ["data": .stringValue("0x01"), "input": .stringValue("0x02")]),
            ("gasPrice", ["gasPrice": .null]),
            ("gasPrice", ["gasPrice": .stringValue("0x0")]),
            ("maxFeePerGas", ["maxFeePerGas": .stringValue("0x1")]),
            ("maxFeePerGas", ["maxPriorityFeePerGas": .stringValue("0x0")]),
            ("gasPrice", ["gasPrice": .stringValue("0x1"), "maxFeePerGas": .stringValue("0x1")]),
            ("type", ["type": .unsignedIntValue(2), "gasPrice": .stringValue("0x1")]),
            ("accessList", ["accessList": .arrayValue([.dictionaryValue([:])])]),
            ("root", ["authorizationList": .arrayValue([])]),
            ("maxFeePerGas", ["maxFeePerGas": .stringValue("0x1"), "maxPriorityFeePerGas": .stringValue("0x2")])
        ]

        for row in cases {
            assertBadField(row.rejected, try parse(row.fields), "\(row.fields)")
        }

        let low: [String: JSON] = ["maxFeePerGas": .stringValue("0x1"), "maxPriorityFeePerGas": .stringValue("0x0")]
        assertBadField("type", try DAppEthereumTransaction(json: request(low), chainId: "0x1", forcesLegacy: true))
        let transaction = try parse(low)
        assertBadField("maxFeePerGas", try transaction.resolveFee(using: automatic))
        assertBadField("maxFeePerGas", try transaction.resolveFee(using: automatic.forcingLegacy()))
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

    func assertBadField<T>(
        _ field: String,
        _ expression: @autoclosure () throws -> T,
        _ message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let label = "Expected rejection of \(field) \(message)"
        XCTAssertThrowsError(try expression(), label, file: file, line: line) { error in
            guard case let DAppOperationConfirmInteractorError.extrinsicBadField(name) = error else {
                return XCTFail("Expected bad field \(field), got \(error) \(message)", file: file, line: line)
            }
            XCTAssertEqual(name, field, message, file: file, line: line)
        }
    }

    func checkDynamic(_ json: JSON, tip: String, expectedFee: BigUInt) throws {
        let label = "Priority fee \(tip)"
        let transaction = try DAppEthereumTransaction(json: json, chainId: "0x1", forcesLegacy: false)
        let quote = try transaction.resolveFee(using: automatic)
        let details = try rendered(transaction.details(for: quote.transactionPrice))
        XCTAssertEqual(details.maxPriorityFeePerGas?.stringValue, tip, label)
        XCTAssertEqual(details.maxFeePerGas?.stringValue, "0x2cb417800", label)
        XCTAssertEqual(details.gas?.stringValue, "0x61a8", label)
        XCTAssertEqual(quote.fee, expectedFee, label)
        XCTAssertEqual(quote.reserve, 300_000_000_000_000, label)
        XCTAssertNil(details.gasPrice, label)

        let bytes = try signed(transaction, price: quote.transactionPrice)
        XCTAssertEqual(bytes.first, 2, label)
        let fields = try XCTUnwrap(RLP.decode(Data(bytes.dropFirst()))?[0], label)
        XCTAssertEqual(fields.count, 12, label)
        XCTAssertEqual(details.accessList, .arrayValue([]), label)
        guard case .noItem = try XCTUnwrap(fields[8], label).content else {
            return XCTFail("Expected an empty signed access list for tip \(tip)")
        }

        XCTAssertEqual(BigUInt(try XCTUnwrap(fields[2]?.data)), BigUInt.fromHexString(tip), label)
        XCTAssertEqual(BigUInt(try XCTUnwrap(fields[3]?.data)), 12_000_000_000, label)
        XCTAssertEqual(BigUInt(try XCTUnwrap(fields[4]?.data)), 25_000, label)
    }
}
