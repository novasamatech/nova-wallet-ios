import XCTest
import Keystore_iOS
import NovaAuth
@testable import novawallet

final class ExchangerSimulationTests: XCTestCase {
    func testStoredScenarioIsSentOnQuoteOrderAndStatusOnly() throws {
        let context = try ExchangerApiTestContext()
        let client = context.createClient(simulation: makeSimulation(scenario: .onHold))
        let body = ExchangerApiExamples.createdOrder.replacingOccurrences(
            of: "0123456789abcd",
            with: "simulated0123456789abcd"
        )
        context.replies = [.success(ExchangerApiExamples.quote), .success(body)]

        _ = try? context.run(client.createQuoteWrapper(for: ExchangerApiExamples.quoteRequest))
        let order = try context.run(client.createOrderWrapper(for: ExchangerApiExamples.orderRequest))
        _ = try? context.run(client.createOrderStatusWrapper(
            orderId: order.orderId,
            orderKey: order.orderKey,
            intent: .background
        ))
        _ = try? context.run(client.createRegionCheckWrapper(intent: .userDriven))
        _ = try? context.run(client.createAssetsWrapper(intent: .userDriven))

        let simulated = ["X-Nova-Simulation": "on_hold"]
        let status = ["X-Nova-Simulation": "on_hold", "X-Order-Key": ExchangerApiExamples.orderKey]
        XCTAssertEqual(context.sentRequests.map(\.headers), [simulated, simulated, status, [:], [:]])
    }

    func testSimulationAtDispatchRejectsRealOrderIdEvenIfDisabledLater() throws {
        for scenarioAfterSend: ExchangerSimulationScenario? in [.onHold, nil] {
            let context = try ExchangerApiTestContext()
            let simulation = makeSimulation(scenario: .onHold)
            context.replies = [.success(ExchangerApiExamples.createdOrder)]
            context.onSend = { simulation.scenario = scenarioAfterSend }
            let client = context.createClient(simulation: simulation)

            let error = context.runError(client.createOrderWrapper(for: ExchangerApiExamples.orderRequest))

            XCTAssertEqual(error, .orderMayExist, "Scenario after send: \(String(describing: scenarioAfterSend))")
            XCTAssertEqual(context.sentRequests.first?.headers, ["X-Nova-Simulation": "on_hold"])
            XCTAssertEqual(simulation.scenario, scenarioAfterSend)
        }
    }

    func testSimulationPreservesTransportFailureAfterOrderDispatch() throws {
        let context = try ExchangerApiTestContext()
        context.replies = [.failure(NovaAuthError.transport(.timedOut))]
        let client = context.createClient(simulation: makeSimulation(scenario: .onHold))

        XCTAssertEqual(context.runError(client.createOrderWrapper(for: ExchangerApiExamples.orderRequest)), .orderMayExist)
        XCTAssertEqual(context.sentPaths, ["/v1/exchanger-a/orders"])
    }

    func testSimulatedOrderWithSimulatedIdIsAccepted() throws {
        let context = try ExchangerApiTestContext()
        let body = ExchangerApiExamples.createdOrder.replacingOccurrences(of: "0123456789abcd", with: "simulated0123456789abcd")
        context.replies = [.success(body)]
        let client = context.createClient(simulation: makeSimulation(scenario: .onHold))

        let order = try context.run(client.createOrderWrapper(for: ExchangerApiExamples.orderRequest))

        XCTAssertEqual(order.orderId, "simulated0123456789abcd")
    }

    private func makeSimulation(scenario: ExchangerSimulationScenario) -> ExchangerSettingsSimulation {
        let settings = InMemorySettingsManager()
        settings.exchangerSimulationScenario = scenario
        return ExchangerSettingsSimulation(settingsManager: settings)
    }
}
