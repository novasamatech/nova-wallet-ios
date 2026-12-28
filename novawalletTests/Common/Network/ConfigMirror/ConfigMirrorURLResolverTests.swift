import XCTest
@testable import novawallet

final class ConfigMirrorURLResolverTests: XCTestCase {
    private let resolver = ConfigMirrorURLResolver.shared
    private let repository = "https://raw.githubusercontent.com/novasamatech/nova-utils"

    func testMapsBothMasterURLsKeepingOnlyTheEncodedFilePath() throws {
        let path = "icons/My%20Token%2B1.svg"
        let expected = ApplicationConfig.shared.configMirrorBaseURL.absoluteString + path

        for branch in ["master", "refs/heads/master"] {
            let url = try XCTUnwrap(URL(string: "\(repository)/\(branch)/\(path)?v=1#icon"))

            XCTAssertEqual(resolver.mirrorURL(for: url)?.absoluteString, expected)
        }
    }

    func testIgnoresURLsOutsideConfiguredDirectories() throws {
        let urls = [
            "https://example.org/novasamatech/nova-utils/master/chains.json",
            "\(repository)/master-next/chains.json",
            "\(repository)/master/",
            "\(repository)/master/chains/%2E%2E%2Fother.json"
        ]

        for url in urls {
            let original = try XCTUnwrap(URL(string: url))

            XCTAssertNil(resolver.mirrorURL(for: original), url)
        }
    }
}
