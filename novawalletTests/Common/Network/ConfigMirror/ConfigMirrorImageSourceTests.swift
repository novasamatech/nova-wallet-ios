import XCTest
import Kingfisher
import Operation_iOS
import UIKit
@testable import novawallet

final class ConfigMirrorImageSourceTests: XCTestCase {
    private typealias Stub = ConfigMirrorStubURLProtocol

    private let original = ApplicationConfig.shared.configMirrorSources[0].appendingPathComponent("icons/test.png")
    private let size = CGSize(width: 8, height: 8)
    private var manager: KingfisherManager!

    private var mirror: URL {
        ConfigMirrorURLResolver.shared.mirrorURL(for: original)!
    }

    private var imageData: Data {
        UIGraphicsImageRenderer(size: size).pngData { context in
            UIColor.blue.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    override func setUp() {
        super.setUp()

        let name = UUID().uuidString
        let downloader = ImageDownloader(name: name)
        downloader.sessionConfiguration = Stub.configuration
        manager = KingfisherManager(downloader: downloader, cache: ImageCache(name: name))
    }

    override func tearDown() {
        manager.cache.clearCache()
        manager = nil
        Stub.stub([:])
        super.tearDown()
    }

    func testKeepsOriginalCacheKeyAndOneAlternative() throws {
        let image = ConfigMirrorImageSource(url: original)
        let alternatives = try XCTUnwrap(KingfisherParsedOptionsInfo(image.options).alternativeSources)

        XCTAssertEqual(image.source.url, mirror)
        XCTAssertEqual(image.source.cacheKey, original.absoluteString)
        XCTAssertEqual(alternatives.compactMap(\.url), [original])
        XCTAssertEqual(alternatives.map(\.cacheKey), [original.absoluteString])
    }

    func testUnrelatedSourceIsUnchanged() {
        let url = URL(string: "https://example.org/logo.png")!
        let image = ConfigMirrorImageSource(url: url)

        XCTAssertEqual(image.source.url, url)
        XCTAssertTrue(image.options.isEmpty)
    }

    func testCommonImageFallsBackOnCorruptMirrorImage() throws {
        Stub.stub([mirror: .response(200, Data("invalid".utf8)), original: .response(200, imageData)])
        let info = CommonImageInfo(size: size, scale: 1, url: original)
        let provider = CommonRemoteImageProvider(imageManager: manager)

        try run(provider.downloadImageOperation(using: info))

        XCTAssertEqual(Stub.requests.compactMap(\.url), [mirror, original])
        XCTAssertTrue(manager.cache.isCached(forKey: original.absoluteString))
    }

    func testChainLogoLoadsFromMirrorAndUsesProviderCacheKey() throws {
        Stub.stub([mirror: .response(200, imageData)])
        let info = ChainLogoImageInfo(size: size, scale: 1, type: .remoteTransparent(original))
        let provider = ChainLogoRemoteImageProvider(imageManager: manager)

        try run(provider.downloadImageOperation(using: info))

        XCTAssertEqual(Stub.requests.compactMap(\.url), [mirror])
        XCTAssertTrue(manager.cache.isCached(forKey: try XCTUnwrap(info.type?.cacheKey)))
    }

    func testCompletedDownloadsReleaseTheirOperations() throws {
        let cases: [(Stub.Response, Stub.Response?, Bool)] = [
            (.response(200, imageData), nil, true),
            (.response(404, Data()), .response(200, imageData), true),
            (.response(404, Data()), .failure(.cannotConnectToHost), false)
        ]
        let provider = CommonRemoteImageProvider(imageManager: manager)
        let info = CommonImageInfo(size: size, scale: 1, url: original)

        for (primary, fallback, succeeds) in cases {
            var responses = [mirror: primary]
            responses[original] = fallback
            Stub.stub(responses)

            weak var retained: BaseOperation<UIImage>?
            try autoreleasepool {
                let operation = provider.downloadImageOperation(using: info)
                retained = operation
                if succeeds {
                    try run(operation)
                } else {
                    XCTAssertThrowsError(try run(operation))
                }
            }

            let released = NSPredicate { _, _ in retained == nil }
            wait(for: [XCTNSPredicateExpectation(predicate: released, object: nil)], timeout: 2)
        }
    }

    private func run(_ operation: BaseOperation<UIImage>) throws {
        let finished = expectation(description: "Image loaded")
        let queue = OperationQueue()
        operation.completionBlock = { finished.fulfill() }
        queue.addOperation(operation)
        wait(for: [finished], timeout: 5)
        _ = try operation.extractNoCancellableResultData()
    }
}
