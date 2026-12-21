import XCTest
import Kingfisher
import Operation_iOS
@testable import novawallet

private final class BannersFetchFactorySpy: BaseFetchOperationFactory {
    private(set) var urls: [URL] = []

    override func createRequestFactory(
        from url: URL,
        shouldUseCache: Bool,
        timeout: TimeInterval?
    ) -> BlockNetworkRequestFactory {
        urls.append(url)

        return super.createRequestFactory(from: url, shouldUseCache: shouldUseCache, timeout: timeout)
    }
}

final class BannersUrlTests: XCTestCase {
    func testBannerListAndLocalizationResolveToMirror() throws {
        let config = ApplicationConfig.shared
        let fetchFactory = BannersFetchFactorySpy()
        let operationManager = OperationManager(operationQueue: OperationQueue())
        let imageManager = KingfisherManager.shared
        let banners = BannersFetchOperationFactory(
            domain: .assets,
            bannersContentPath: config.bannersContentPath,
            fetchOperationFactory: fetchFactory,
            imageRetrieveOperationFactory: ImageRetrieveOperationFactory(
                imageManager: imageManager,
                remoteProvider: CommonRemoteImageProvider(imageManager: imageManager)
            ),
            operationManager: operationManager
        )
        let localization = BannersLocalizationFactory(
            domain: .assets,
            bannersContentPath: config.bannersContentPath,
            fetchOperationFactory: fetchFactory,
            textHeightOperationFactory: TextHeightOperationFactory(),
            operationManager: operationManager
        )

        let image = CommonImageInfo(size: .zero, scale: 1)
        _ = banners.createWrapper(backgroundImageInfo: image, contentImageInfo: image)
        _ = localization.createWrapper(for: Locale(identifier: "en"), availableWidth: 320)

        let directory = config.configMirrorBaseURL.absoluteString + "banners/v2/content/assets/"
        let urls = try fetchFactory.urls.map { try XCTUnwrap(ConfigMirrorURLResolver.shared.mirrorURL(for: $0)) }
        let list = try XCTUnwrap(urls.first)
        let translation = try XCTUnwrap(urls.last)

        XCTAssertTrue(list.absoluteString.hasPrefix(directory + "banners"))
        XCTAssertTrue(translation.absoluteString.hasPrefix(directory + "localized"))
        XCTAssertEqual(translation.lastPathComponent, "en.json")
    }
}
