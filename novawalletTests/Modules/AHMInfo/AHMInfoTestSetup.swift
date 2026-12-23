import Foundation
import Cuckoo
import Operation_iOS
@testable import novawallet

final class AHMInfoTestSetup {
    let sourceChain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0)
    let destinationChain: ChainModel
    let notMigratedChain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0)

    let fetchOperationFactory = MockAHMInfoFetchOperationFactoryProtocol()
    let operationQueue = OperationQueue()

    private(set) lazy var info = AHMRemoteData(
        sourceData: .init(chainId: sourceChain.chainId, assetId: 0, minBalance: 100, averageFee: 10),
        destinationData: .init(chainId: destinationChain.chainId, assetId: 0, minBalance: 1, averageFee: 1),
        blockNumber: 1000,
        timestamp: 1_762_243_200,
        newTokenNames: ["USDT"],
        bannerPath: .ahmPolkadot,
        migrationInProgress: false,
        wikiURL: URL(string: "https://example.com")!
    )

    private(set) lazy var repository = AHMInfoRepository(fetchOperationFactory: fetchOperationFactory)

    private(set) lazy var chainRegistry = MockChainRegistryProtocol().applyDefault(
        for: [sourceChain, destinationChain, notMigratedChain]
    )

    init() {
        destinationChain = ChainModelGenerator.generateChain(
            parentId: sourceChain.chainId,
            generatingAssets: 2,
            addressPrefix: 0
        )

        let info = info

        stub(fetchOperationFactory) { stub in
            when(stub.createWrapper()).then { .createWithResult([info]) }
        }
    }

    func run<T>(_ wrapper: CompoundOperationWrapper<T>) throws -> T {
        operationQueue.addOperations(wrapper.allOperations, waitUntilFinished: true)

        return try wrapper.targetOperation.extractNoCancellableResultData()
    }
}
