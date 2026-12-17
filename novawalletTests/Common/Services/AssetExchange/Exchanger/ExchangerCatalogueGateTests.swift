import XCTest
import Cuckoo
@testable import novawallet

final class ExchangerCatalogueGateTests: XCTestCase {
    func testFundingWaitsForCatalogueAndGraphInEitherOrder() {
        let tao = ChainModelGenerator.generateChain(
            defaultChainId: KnowChainId.bittensor, generatingAssets: 1, addressPrefix: 42
        )
        let assetHub = ChainModelGenerator.generateChain(
            defaultChainId: KnowChainId.polkadotAssetHub, generatingAssets: 1, addressPrefix: 0
        )
        let registry = MockChainRegistryProtocol().applyDefault(for: [tao, assetHub])
        let pay = ChainAssetId(chainId: assetHub.chainId, assetId: 0)
        let receive = ChainAssetId(chainId: tao.chainId, assetId: 0)
        let catalogue = ExchangerAssetList(
            assets: [
                ExchangerListedAsset(chainAssetId: pay, canSend: true, canReceive: false),
                ExchangerListedAsset(chainAssetId: receive, canSend: false, canReceive: true)
            ],
            freshUntil: 60
        )

        func matches(_ state: ExchangerAvailabilityState, _ origins: Set<ChainAssetId>) -> Bool {
            let graph = MockAssetsExchangeGraphProtocol()
            stub(graph) { stub in
                stub.exchangerOrigins(for: any()).thenReturn(origins)
            }

            return ExchangerCatalogueGate().matchesFundingRoutes(
                to: receive, in: graph, availability: state, chainRegistry: registry
            )
        }

        XCTAssertFalse(matches(.init(region: .available, catalogue: nil, isRefreshing: true), []))
        XCTAssertFalse(matches(.init(region: .none, catalogue: catalogue, isRefreshing: true), [pay]))
        XCTAssertFalse(matches(.init(region: .available, catalogue: catalogue, isRefreshing: true), [pay]))
        XCTAssertFalse(matches(.init(region: .available, catalogue: catalogue), []))
        XCTAssertTrue(matches(.init(region: .available, catalogue: catalogue), [pay]))
        XCTAssertFalse(matches(.init(region: .refused, catalogue: catalogue), [pay]))
        XCTAssertTrue(matches(.init(region: .refused, catalogue: catalogue), []))
        XCTAssertTrue(matches(.init(region: .available, catalogue: nil), []))
        XCTAssertTrue(matches(.init(region: .available, catalogue: .init(assets: [], freshUntil: 60)), []))
    }

    func testFundingOriginsMatchOnlySendersForAnEligibleDestination() {
        let chain = ChainModelGenerator.generateChain(generatingAssets: 3, addressPrefix: 42)
        let registry = MockChainRegistryProtocol().applyDefault(for: [chain])
        let sender = ChainAssetId(chainId: chain.chainId, assetId: 0)
        let both = ChainAssetId(chainId: chain.chainId, assetId: 1)
        let receiver = ChainAssetId(chainId: chain.chainId, assetId: 2)
        let list = ExchangerAssetList(assets: [
            .init(chainAssetId: sender, canSend: true, canReceive: false),
            .init(chainAssetId: both, canSend: true, canReceive: true),
            .init(chainAssetId: receiver, canSend: false, canReceive: true)
        ], freshUntil: 60)

        func matches(_ destination: ChainAssetId, _ origins: Set<ChainAssetId>) -> Bool {
            let graph = MockAssetsExchangeGraphProtocol()
            stub(graph) { stub in
                stub.exchangerOrigins(for: equal(to: destination)).thenReturn(origins)
            }

            return ExchangerCatalogueGate().matchesFundingRoutes(
                to: destination,
                in: graph,
                availability: .init(region: .available, catalogue: list),
                chainRegistry: registry
            )
        }

        XCTAssertTrue(matches(sender, []))
        XCTAssertFalse(matches(sender, [both]))
        XCTAssertTrue(matches(both, [sender]))
        XCTAssertFalse(matches(both, [sender, both]))
        XCTAssertFalse(matches(both, [sender, receiver]))
        XCTAssertTrue(matches(receiver, [sender, both]))
        XCTAssertFalse(matches(receiver, [sender]))
    }

    func testGateAdmitsBittensorAndDropsUnknownChains() {
        let assetHub = ChainModelGenerator.generateChain(
            defaultChainId: KnowChainId.polkadotAssetHub,
            generatingAssets: 2,
            addressPrefix: 0
        )

        let ethereum = ChainModelGenerator.generateChain(
            assets: [ChainModelGenerator.generateAssetWithId(0, type: .evmNative)],
            defaultChainId: KnowChainId.ethereum,
            addressPrefix: 0,
            hasSubstrateRuntime: false,
            isEthereumBased: true
        )

        let bittensor = ChainModelGenerator.generateChain(
            defaultChainId: KnowChainId.bittensor,
            generatingAssets: 1,
            addressPrefix: 42
        )

        let listedIds = [
            ChainAssetId(chainId: KnowChainId.polkadotAssetHub, assetId: 0),
            ChainAssetId(chainId: KnowChainId.polkadotAssetHub, assetId: 1),
            ChainAssetId(chainId: KnowChainId.polkadotAssetHub, assetId: 7),
            ChainAssetId(chainId: KnowChainId.ethereum, assetId: 0),
            ChainAssetId(chainId: KnowChainId.bittensor, assetId: 0),
            ChainAssetId(chainId: KnowChainId.polkadot, assetId: 0)
        ]

        let list = ExchangerAssetList(
            assets: listedIds.map { ExchangerListedAsset(chainAssetId: $0, canSend: true, canReceive: true) },
            freshUntil: 60
        )

        let gate = ExchangerCatalogueGate()
        let chains = [assetHub, ethereum, bittensor].reduce(into: [ChainModel.Id: ChainModel]()) {
            $0[$1.chainId] = $1
        }

        let admitted = gate.admittedAssets(in: list, chains: chains)

        XCTAssertEqual(Set(admitted.keys), Set([listedIds[0], listedIds[1], listedIds[3], listedIds[4]]))
        XCTAssertEqual(gate.admittedPairs(in: admitted).count, 12)
    }
}
