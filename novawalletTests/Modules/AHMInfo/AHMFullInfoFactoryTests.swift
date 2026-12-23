import XCTest
@testable import novawallet

final class AHMFullInfoFactoryTests: XCTestCase {
    func testInfoIsReturnedForMigratedChain() throws {
        // given
        let setup = AHMInfoTestSetup()
        let factory = createFactory(for: setup)

        // when
        let info = try setup.run(factory.fetch(by: setup.sourceChain.chainId))

        // then
        let expectedInfo = AHMFullInfo(
            info: setup.info,
            sourceChain: setup.sourceChain,
            destinationChain: setup.destinationChain,
            asset: try XCTUnwrap(setup.sourceChain.asset(for: 0))
        )

        XCTAssertEqual(info, expectedInfo)
    }

    func testNotMigratedChainHasNoInfo() throws {
        // given
        let setup = AHMInfoTestSetup()
        let factory = createFactory(for: setup)

        // when
        let info = try setup.run(factory.fetch(by: setup.notMigratedChain.chainId))

        // then
        XCTAssertNil(info)
    }
}

// MARK: - Private

private extension AHMFullInfoFactoryTests {
    func createFactory(for setup: AHMInfoTestSetup) -> AHMFullInfoFactory {
        AHMFullInfoFactory(
            chainRegistry: setup.chainRegistry,
            ahmInfoRepository: setup.repository
        )
    }
}
