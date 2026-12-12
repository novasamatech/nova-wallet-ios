import XCTest
import Keystore_iOS
@testable import novawallet

final class ExchangerSimulationTests: XCTestCase {
    func testStoredScenarioIsSentOnQuoteOrderAndStatusOnly() throws {
        let context = try ExchangerApiTestContext()
        let client = context.createClient(simulation: makeSimulation(scenario: .onHold))

        _ = try? context.run(client.createQuoteWrapper(for: ExchangerApiExamples.quoteRequest))
        _ = try? context.run(client.createOrderWrapper(for: ExchangerApiExamples.orderRequest))
        _ = try? context.run(client.createOrderStatusWrapper(orderId: "simulated0123456789abcd", intent: .background))
        _ = try? context.run(client.createRegionCheckWrapper(intent: .userDriven))
        _ = try? context.run(client.createAssetsWrapper(intent: .userDriven))

        let simulated = ["X-Nova-Simulation": "on_hold"]
        XCTAssertEqual(context.sentRequests.map(\.headers), [simulated, simulated, simulated, [:], [:]])
    }

    func testSimulatedOrderWithProviderIdMayExist() throws {
        let context = try ExchangerApiTestContext()
        context.replies = [.success(ExchangerApiExamples.createdOrder)]
        let client = context.createClient(simulation: makeSimulation(scenario: .onHold))

        XCTAssertEqual(context.runError(client.createOrderWrapper(for: ExchangerApiExamples.orderRequest)), .orderMayExist)
    }

    func testSimulatedOrderWithSimulatedIdIsAccepted() throws {
        let context = try ExchangerApiTestContext()
        let body = ExchangerApiExamples.createdOrder.replacingOccurrences(of: "0123456789abcd", with: "simulated0123456789abcd")
        context.replies = [.success(body)]
        let client = context.createClient(simulation: makeSimulation(scenario: .onHold))

        XCTAssertNoThrow(try context.run(client.createOrderWrapper(for: ExchangerApiExamples.orderRequest)))
    }

    private func makeSimulation(scenario: ExchangerSimulationScenario) -> ExchangerSettingsSimulation {
        let settings = InMemorySettingsManager()
        settings.exchangerSimulationScenario = scenario
        return ExchangerSettingsSimulation(settingsManager: settings)
    }
}
