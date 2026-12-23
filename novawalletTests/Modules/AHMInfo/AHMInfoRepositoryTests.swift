import XCTest
import Cuckoo
@testable import novawallet

final class AHMInfoRepositoryTests: XCTestCase {
    func testMigratedChainInfoIsRequestedOnce() throws {
        // given
        let setup = AHMInfoTestSetup()

        // when
        let firstInfo = try setup.run(setup.repository.fetch(by: setup.sourceChain.chainId))
        let secondInfo = try setup.run(setup.repository.fetch(by: setup.sourceChain.chainId))

        // then
        XCTAssertEqual(firstInfo, setup.info)
        XCTAssertEqual(secondInfo, setup.info)
        verify(setup.fetchOperationFactory, times(1)).createWrapper()
    }
}
