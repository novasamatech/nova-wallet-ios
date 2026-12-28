import Foundation
import Operation_iOS

final class OperationManagerFacade {
    static let sharedDefaultQueue: OperationQueue = {
        let queue = OperationQueue()
        return queue
    }()

    static let runtimeBuildingQueue: OperationQueue = {
        let operationQueue = OperationQueue()
        operationQueue.qualityOfService = .userInitiated
        return operationQueue
    }()

    static let runtimeSyncQueue: OperationQueue = {
        let operationQueue = OperationQueue()
        operationQueue.qualityOfService = .userInitiated
        return operationQueue
    }()

    static let fileDownloadQueue: OperationQueue = {
        let operationQueue = OperationQueue()
        operationQueue.qualityOfService = .userInitiated
        return operationQueue
    }()

    static let assetsSyncQueue: OperationQueue = {
        let operationQueue = OperationQueue()
        operationQueue.qualityOfService = .userInitiated
        return operationQueue
    }()

    static let giftPayoutQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .utility
        return queue
    }()

    static let assetsRepositoryQueue: OperationQueue = {
        let operationQueue = OperationQueue()
        operationQueue.qualityOfService = .userInitiated
        return operationQueue
    }()

    static let nftQueue: OperationQueue = {
        let operationQueue = OperationQueue()
        return operationQueue
    }()

    static let cloudBackupQueue: OperationQueue = {
        let operationQueue = OperationQueue()
        return operationQueue
    }()

    static let pendingMultisigQueue: OperationQueue = {
        let operationQueue = OperationQueue()
        return operationQueue
    }()

    static let assetVisibilityQueue: OperationQueue = {
        let operationQueue = OperationQueue()
        operationQueue.maxConcurrentOperationCount = 1
        return operationQueue
    }()

    /// Serial: the analytics queue's enqueue -> trim and peek -> drop sequences must not interleave.
    static let analyticsQueue: OperationQueue = {
        let operationQueue = OperationQueue()
        operationQueue.maxConcurrentOperationCount = 1
        return operationQueue
    }()

    static let novaAuthOwnerQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "nova.auth.owner"
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    static let novaAuthBootstrapQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "nova.auth.bootstrap"
        queue.maxConcurrentOperationCount = 4
        return queue
    }()

    static let novaAuthRequestQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "nova.auth.requests"
        return queue
    }()

    static let sharedManager = OperationManager(operationQueue: sharedDefaultQueue)
}
