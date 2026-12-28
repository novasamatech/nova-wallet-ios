import XCTest
import Operation_iOS
@testable import novawallet

final class ConfigMirrorFetchOperationFactoryTests: XCTestCase {
    private typealias Stub = ConfigMirrorStubURLProtocol

    private let original = ApplicationConfig.shared.chainListURL
    private let data = Data("[1,2]".utf8)
    private let session = URLSession(configuration: Stub.configuration)

    private var mirror: URL {
        ConfigMirrorURLResolver.shared.mirrorURL(for: original)!
    }

    override func tearDown() {
        session.invalidateAndCancel()
        Stub.stub([:])
        super.tearDown()
    }

    func testMirrorSuccessSkipsOriginalAndPreservesCachePolicy() throws {
        Stub.stub([mirror: .response(200, data)])

        let wrapper = DataOperationFactory(timeout: 10, ignoresCache: true).createFetchWrapper(from: original)

        XCTAssertEqual(try run(wrapper), data)
        XCTAssertEqual(Stub.requests.compactMap(\.url), [mirror])
        XCTAssertEqual(Stub.requests.first?.timeoutInterval, 5)
        XCTAssertEqual(Stub.requests.first?.cachePolicy, .reloadIgnoringLocalAndRemoteCacheData)
    }

    func testTimeoutFallsBackWithOriginalRequestTimeout() throws {
        Stub.stub([mirror: .failure(.timedOut), original: .response(200, data)])
        let wrapper = DataOperationFactory(timeout: 12).createFetchWrapper(from: original)

        XCTAssertEqual(try run(wrapper), data)
        XCTAssertEqual(Stub.requests.compactMap(\.url), [mirror, original])
        XCTAssertEqual(Stub.requests.map(\.timeoutInterval), [6, 12])
    }

    func testTypedDecodeFailureFallsBack() throws {
        Stub.stub([mirror: .response(200, Data("invalid".utf8)), original: .response(200, data)])

        let wrapper: CompoundOperationWrapper<[Int]> = BaseFetchOperationFactory().createFetchWrapper(from: original)

        XCTAssertEqual(try run(wrapper), [1, 2])
        XCTAssertEqual(Stub.requests.compactMap(\.url), [mirror, original])
    }

    func testJSONProviderRejectsWrongShapeAndEvictsCachedResponse() throws {
        let cache = try XCTUnwrap(session.configuration.urlCache)
        let request = URLRequest(url: mirror)
        let response = try XCTUnwrap(HTTPURLResponse(url: mirror, statusCode: 200, httpVersion: nil, headerFields: nil))
        let invalid = Data("{}".utf8)
        cache.storeCachedResponse(CachedURLResponse(response: response, data: invalid), for: request)
        XCTAssertNotNil(cache.cachedResponse(for: request))
        Stub.stub([mirror: .response(200, invalid), original: .response(200, data)])

        let wrapper = JsonSingleProviderSource<[Int]>(url: original).fetchOperation()

        XCTAssertEqual(try run(wrapper), [1, 2])
        XCTAssertEqual(Stub.requests.compactMap(\.url), [mirror, original])
        XCTAssertNil(cache.cachedResponse(for: request))
    }

    func testBothFailReturnsOriginalError() {
        Stub.stub([mirror: .response(404, data), original: .failure(.cannotConnectToHost)])

        XCTAssertThrowsError(try run(DataOperationFactory().createFetchWrapper(from: original))) { error in
            XCTAssertEqual((error as? URLError)?.code, .cannotConnectToHost)
        }
    }

    func testUnrelatedURLIsSingleRequest() throws {
        let url = URL(string: "https://example.org/file.json")!
        Stub.stub([url: .response(200, data)])

        let wrapper = DataOperationFactory().createFetchWrapper(from: url)

        XCTAssertEqual(try run(wrapper), data)
        XCTAssertEqual(Stub.requests.compactMap(\.url), [url])
    }

    func testCancelledMirrorDoesNotStartOriginal() throws {
        Stub.stub([original: .response(200, data)])
        let wrapper = DataOperationFactory().createFetchWrapper(from: original)
        let mirrorOperation = try XCTUnwrap(wrapper.dependencies.first)
        mirrorOperation.cancel()
        let target = try XCTUnwrap(wrapper.targetOperation as? NetworkOperation<Data>)
        target.networkSession = session
        target.start()

        XCTAssertTrue(target.isFinished)
        XCTAssertThrowsError(try target.extractNoCancellableResultData()) { error in
            guard case BaseOperationError.parentOperationCancelled = error else {
                return XCTFail("Expected cancellation, received \(error)")
            }
        }
        XCTAssertTrue(Stub.requests.isEmpty)
    }

    private func run<T>(_ wrapper: CompoundOperationWrapper<T>) throws -> T {
        for operation in wrapper.allOperations {
            let network = try XCTUnwrap(operation as? NetworkOperation<T>)
            network.networkSession = session
        }

        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let finished = expectation(description: "Fetch completed")
        wrapper.targetOperation.completionBlock = { finished.fulfill() }
        queue.addOperations(wrapper.allOperations, waitUntilFinished: false)
        wait(for: [finished], timeout: 3)

        return try wrapper.targetOperation.extractNoCancellableResultData()
    }
}
