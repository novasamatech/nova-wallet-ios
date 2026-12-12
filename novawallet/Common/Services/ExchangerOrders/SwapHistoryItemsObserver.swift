import Foundation
import Operation_iOS

protocol SwapHistoryItemsObserving: AnyObject {
    func start(for metaId: MetaAccountModel.Id, onChange: @escaping ([SwapHistoryRecord]) -> Void)
    func stop()
}

final class SwapHistoryItemsObserver {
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
    func start(for metaId: MetaAccountModel.Id, onChange: @escaping ([SwapHistoryRecord]) -> Void) {
        stop()

        let provider = subscriptionFactory.getRecordsProvider(for: metaId)
        self.provider = provider

        let options = StreamableProviderObserverOptions(
            alwaysNotifyOnRefresh: false,
            waitsInProgressSyncOnAdd: false,
            initialSize: 0,
            refreshWhenEmpty: true
        )

        provider.addObserver(
            self,
            deliverOn: .main,
            executing: { [weak self] changes in
                guard let self else {
                    return
                }

                records = changes.mergeToDict(records)
                onChange(records.values.sorted { $0.createdAt > $1.createdAt })
            },
            failing: { [weak self] error in
                self?.logger.error("Swap history subscription failed: \(error)")
            },
            options: options
        )
    }

    func stop() {
        provider?.removeObserver(self)
        provider = nil
        records = [:]
    }
}
