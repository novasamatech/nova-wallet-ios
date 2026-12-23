import XCTest
@testable import novawallet

final class OpenAHMUrlParsingServiceTests: XCTestCase {
    func testLinkWithMigratedChainOpensMigrationInfo() throws {
        // given
        let setup = AHMInfoTestSetup()

        // when
        let result = try parse(chainId: setup.sourceChain.chainId, setup: setup)

        // then
        guard case let .success(.assetHubMigration(navigation)) = result else {
            return XCTFail("Unexpected result: \(result)")
        }

        XCTAssertEqual(navigation.config, setup.info)
    }

    func testLinkWithNotMigratedChainFails() throws {
        // given
        let setup = AHMInfoTestSetup()

        // when
        let result = try parse(chainId: setup.notMigratedChain.chainId, setup: setup)

        // then
        guard case .failure(.openAHMScreen(.migrationDataNotFound)) = result else {
            return XCTFail("Unexpected result: \(result)")
        }
    }
}

// MARK: - Private

private extension OpenAHMUrlParsingServiceTests {
    func parse(
        chainId: ChainModel.Id,
        setup: AHMInfoTestSetup
    ) throws -> Result<UrlHandlingScreen, OpenScreenUrlParsingError> {
        let url = try XCTUnwrap(URL(string: "novawallet://nova/open/ahm?chainId=\(chainId)"))
        let service = OpenAHMUrlParsingService(
            migrationInfoRepository: setup.repository,
            operationQueue: setup.operationQueue
        )

        let expectation = XCTestExpectation()
        var parsingResult: Result<UrlHandlingScreen, OpenScreenUrlParsingError>?

        service.parse(url: url) { result in
            parsingResult = result
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: Constants.defaultExpectationDuration)

        return try XCTUnwrap(parsingResult)
    }
}
