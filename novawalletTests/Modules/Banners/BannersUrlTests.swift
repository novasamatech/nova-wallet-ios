import XCTest
import Kingfisher
import Operation_iOS
@testable import novawallet

final class BannersUrlTests: XCTestCase {
    func testBannerListAndLocalizationBuildMirrorAndGitHubRequests() throws {
        let config = ApplicationConfig.shared
        let fetchFactory = BaseFetchOperationFactory()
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
        let list = banners.createWrapper(backgroundImageInfo: image, contentImageInfo: image)
        let translation = localization.createWrapper(for: Locale(identifier: "en"), availableWidth: 320)
        let listURLs = try requestURLs(in: list.dependencies, for: [RemoteBannerModel].self)
        let translationURLs = try requestURLs(in: translation.dependencies, for: BannersLocalizedResourcesResponse.self)

        let mirror = config.configMirrorBaseURL.absoluteString + "banners/v2/content/"
        for directory in [mirror, config.bannersContentPath] {
            XCTAssertTrue(listURLs.contains {
                $0.absoluteString.hasPrefix(directory + "assets/banners") && $0.pathExtension == "json"
            })
            XCTAssertTrue(translationURLs.contains {
                $0.absoluteString.hasPrefix(directory + "assets/localized") && $0.lastPathComponent == "en.json"
            })
        }
    }

    private func requestURLs<T>(in operations: [Operation], for _: T.Type) throws -> [URL] {
        try operations.compactMap { operation in
            try (operation as? NetworkOperation<T>)?.requestFactory.createRequest().url
        }
    }
}
