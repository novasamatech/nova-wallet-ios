import XCTest
@testable import novawallet

final class ExchangerCatalogueGateTests: XCTestCase {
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
