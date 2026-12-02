import XCTest
@testable import novawallet
import SubstrateSdk

/// A node connection that only records storage subscriptions and their cancellations, and can answer every
/// subscription made so far the way a node does when nothing is stored under the subscribed keys
final class SubscriptionRecordingEngine: TestJSONRPCEngine {
    private let mutex = NSLock()
    private var methods: [String] = []
    private var keyCounts: [Int] = []
    private var noValueUpdates: [() -> Void] = []

    private(set) var subscribed = XCTestExpectation(description: "Subscribed to storage")
    let cancelled = XCTestExpectation(description: "Unsubscribed from storage")

    override init() {
        subscribed.assertForOverFulfill = false
        cancelled.assertForOverFulfill = false
    }

    var subscribedMethods: [String] {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        return methods
    }

    /// For every subscription made so far, how many storage keys it asked for
    var subscribedKeyCounts: [Int] {
        mutex.lock()

        defer {
            mutex.unlock()
        }

        return keyCounts
    }

    /// From now on a subscription is a failure of the test that waits for the returned expectation
    func expectNoSubscription() -> XCTestExpectation {
        let expectation = XCTestExpectation(description: "Subscribed to storage again")
        expectation.isInverted = true

        mutex.lock()
        subscribed = expectation
        mutex.unlock()

        return expectation
    }

    func expectSubscriptions(count: Int) -> XCTestExpectation {
        XCTNSPredicateExpectation(
            predicate: NSPredicate { [weak self] _, _ in self?.subscribedMethods.count == count },
            object: nil
        )
    }

    func deliverNoValue() {
        mutex.lock()
        let updates = noValueUpdates
        mutex.unlock()

        updates.forEach { $0() }
    }

    override func subscribe<P: Encodable, T: Decodable>(
        _ method: String,
        params: P?,
        unsubscribeMethod _: String,
        updateClosure: @escaping (T) -> Void,
        failureClosure _: @escaping (Error, Bool) -> Void
    ) throws -> UInt16 {
        let update = #"{"block":"0x00","changes":[["0x00",null]]}"#
        let notification = #"{"jsonrpc":"2.0","method":"state_storage","params":{"subscription":"1","result":\#(update)}}"#

        // a storage subscription sends its keys as the only parameter
        let keys = try params.map { try JSONDecoder().decode([[String]].self, from: JSONEncoder().encode($0)) }

        mutex.lock()

        methods.append(method)
        keyCounts.append(keys?.first?.count ?? 0)
        noValueUpdates.append {
            do {
                try updateClosure(JSONDecoder().decode(T.self, from: Data(notification.utf8)))
            } catch {
                XCTFail("Unexpected update type: \(error)")
            }
        }

        let expectation = subscribed

        mutex.unlock()

        expectation.fulfill()

        return 1
    }

    override func cancelForIdentifiers(_: [UInt16]) {
        cancelled.fulfill()
    }
}

/// The chain registry hands out connections of this kind
extension SubscriptionRecordingEngine: ChainConnection {
    var urls: [URL] { [] }

    var state: WebSocketEngine.State { .notConnected(url: nil) }

    func changeUrls(_: [URL]) {}

    func connect() {}

    func disconnect(_: Bool) {}
}
