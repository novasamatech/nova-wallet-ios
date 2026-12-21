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

    func testFallbackPreservesOriginalRequest() throws {
        let failures: [Stub.Response] = [
            .response(404, data), .response(503, data), .response(200, Data()),
            .response(200, Data("invalid".utf8)), .failure(.timedOut)
        ]

        for failure in failures {
            Stub.stub([mirror: failure, original: .response(200, data)])
            let wrapper = DataOperationFactory(timeout: 12).createFetchWrapper(from: original)

            XCTAssertEqual(try run(wrapper), data)
            XCTAssertEqual(Stub.requests.compactMap(\.url), [mirror, original])
            XCTAssertEqual(Stub.requests.map(\.timeoutInterval), [6, 12])
        }
    }

    func testTypedDecodeFailureFallsBack() throws {
        Stub.stub([mirror: .response(200, Data("{}".utf8)), original: .response(200, data)])

        let wrapper: CompoundOperationWrapper<[Int]> = BaseFetchOperationFactory().createFetchWrapper(from: original)

        XCTAssertEqual(try run(wrapper), [1, 2])
        XCTAssertEqual(Stub.requests.compactMap(\.url), [mirror, original])
    }

    func testJSONProviderFallsBackBeforeCommittingToWrongShape() throws {
        Stub.stub([mirror: .response(200, Data("{}".utf8)), original: .response(200, data)])

        let wrapper = JsonSingleProviderSource<[Int]>(url: original).fetchOperation()

        XCTAssertEqual(try run(wrapper), [1, 2])
        XCTAssertEqual(Stub.requests.compactMap(\.url), [mirror, original])
    }

    func testRejectedMirrorResponseIsEvictedButOtherFilesStayCached() throws {
        let cache = try XCTUnwrap(session.configuration.urlCache)
        let invalid = Data("invalid".utf8)
        let other = mirror.appendingPathComponent("other.json")
        try cacheResponse(invalid, for: mirror)
        try cacheResponse(invalid, for: other)

        let request = URLRequest(url: mirror)
        XCTAssertNotNil(cache.cachedResponse(for: request))
        Stub.stub([mirror: .response(200, invalid), original: .failure(.cannotConnectToHost)])

        XCTAssertThrowsError(try run(DataOperationFactory().createFetchWrapper(from: original)))
        XCTAssertNil(cache.cachedResponse(for: request))
        XCTAssertNotNil(cache.cachedResponse(for: URLRequest(url: other)))

        Stub.stub([mirror: .response(200, data)])
        XCTAssertEqual(try run(DataOperationFactory().createFetchWrapper(from: original)), data)
    }

    func testRejectedResponsePreservesDifferentBytesCachedForSameURL() throws {
        let cache = try XCTUnwrap(session.configuration.urlCache)
        try cacheResponse(data, for: mirror)
        Stub.stub([mirror: .response(200, Data("{}".utf8)), original: .response(200, data)])

        let wrapper = JsonSingleProviderSource<[Int]>(url: original).fetchOperation()

        XCTAssertEqual(try run(wrapper), [1, 2])
        XCTAssertEqual(cache.cachedResponse(for: URLRequest(url: mirror))?.data, data)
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

        XCTAssertTrue(wrapper.dependencies.isEmpty)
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

    private func cacheResponse(_ data: Data, for url: URL) throws {
        let cache = try XCTUnwrap(session.configuration.urlCache)
        let response = try XCTUnwrap(HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: nil, headerFields: ["Cache-Control": "max-age=325"]
        ))
        cache.storeCachedResponse(CachedURLResponse(response: response, data: data), for: URLRequest(url: url))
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
