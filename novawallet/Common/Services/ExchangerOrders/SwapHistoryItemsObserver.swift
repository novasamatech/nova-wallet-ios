import Foundation
import Operation_iOS

protocol SwapHistoryItemsObserving: AnyObject {
    func start(for metaId: MetaAccountModel.Id, onChange: @escaping ([String: SwapHistoryRecord]) -> Void)
    func stop()
}

final class SwapHistoryItemsObserver: LocalStorageProviderObserving, AnyProviderAutoCleaning {
    let subscriptionFactory: SwapHistorySubscriptionFactoryProtocol
    let logger: LoggerProtocol

    private var provider: StreamableProvider<SwapHistoryRecord>?
    private var records: [String: SwapHistoryRecord] = [:]

    init(subscriptionFactory: SwapHistorySubscriptionFactoryProtocol, logger: LoggerProtocol) {
        self.subscriptionFactory = subscriptionFactory
        self.logger = logger
    }
}

extension SwapHistoryItemsObserver: SwapHistoryItemsObserving {
    func start(for metaId: MetaAccountModel.Id, onChange: @escaping ([String: SwapHistoryRecord]) -> Void) {
        stop()

        let provider = subscriptionFactory.getRecordsProvider(for: metaId)
        self.provider = provider

        addStreamableProviderObserver(
            for: provider,
            updateClosure: { [weak self, weak provider] changes in
                guard let self, let provider, self.provider === provider else {
                    return
                }

                records = changes.mergeToDict(records)
                onChange(records)
            },
            failureClosure: { [weak self] error in
                self?.logger.error("Swap history subscription failed: \(error)")
            }
        )
    }

    func stop() {
        clear(streamableProvider: &provider)
        records = [:]
    }
}
