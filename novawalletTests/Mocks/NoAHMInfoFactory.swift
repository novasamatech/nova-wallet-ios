import Foundation
@testable import novawallet
import Operation_iOS

/// For tests of screens whose network was not moved to Asset Hub
struct NoAHMInfoFactory: AHMFullInfoFactoryProtocol {
    func fetch(by _: ChainModel.Id) -> CompoundOperationWrapper<AHMFullInfo?> {
        .createWithResult(nil)
    }
}
