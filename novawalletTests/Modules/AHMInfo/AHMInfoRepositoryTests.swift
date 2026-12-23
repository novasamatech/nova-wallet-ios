import XCTest
import Cuckoo
@testable import novawallet

final class AHMInfoRepositoryTests: XCTestCase {
    func testConfigIsRequestedOnceForAllChains() throws {
        // given
        let setup = AHMInfoTestSetup()

        // when
        let firstMissing = try setup.run(setup.repository.fetch(by: setup.notMigratedChain.chainId))
        let secondMissing = try setup.run(setup.repository.fetch(by: setup.notMigratedChain.chainId))
        let migrated = try setup.run(setup.repository.fetch(by: setup.sourceChain.chainId))

        // then
        XCTAssertNil(firstMissing)
        XCTAssertNil(secondMissing)
        XCTAssertEqual(migrated, setup.info)
        verify(setup.fetchOperationFactory, times(1)).createWrapper()
    }
}
