import UIKit
import Foundation_iOS

extension ExchangerOrderTracker {
    static let shared: ExchangerOrderTracking = {
        let store = SwapHistoryStore(storageFacade: UserDataStorageFacade.shared)
        let operationQueue = OperationManagerFacade.sharedDefaultQueue

        return ExchangerOrderTracker(
            apiClient: ExchangerApiClient.shared,
            store: store,
            settler: ExchangerOrderSettler(
                store: store,
                eventCenter: EventCenter.shared,
                visibilityWriter: AssetVisibilityWriter.shared,
                chainRegistry: ChainRegistryFacade.sharedRegistry,
                operationQueue: operationQueue,
                timeProvider: { Date() },
                logger: Logger.shared
            ),
            applicationHandler: ApplicationHandler(),
            operationQueue: operationQueue,
            timeProvider: { Date() },
            isApplicationActive: { UIApplication.shared.applicationState == .active },
            logger: Logger.shared
        )
    }()
}
