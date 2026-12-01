import XCTest
@testable import novawallet

final class ChainModelExternalBalancesTests: XCTestCase {
    func testNativeTokenIsTrackedWithoutStakingConfig() {
        let chain = ChainModelGenerator.generatePoolsChain(nativeStakings: nil)

        XCTAssertEqual(chain.chainAssetsWithExternalBalances(), [chain.nativePoolsChainAsset])
    }

    func testStakingConfigDoesNotChangeTrackedTokens() {
        let withoutConfig = ChainModelGenerator.generatePoolsChain(nativeStakings: nil)
        let withConfig = ChainModelGenerator.generatePoolsChain(
            nativeStakings: [.relaychain, .nominationPools],
            secondaryStakings: [.nominationPools]
        )

        XCTAssertEqual(
            withoutConfig.chainAssetsWithExternalBalances().map(\.asset.assetId),
            withConfig.chainAssetsWithExternalBalances().map(\.asset.assetId)
        )
        XCTAssertEqual(withConfig.secondaryPoolsChainAsset.externalBalanceSources, [])
    }

    func testChainWithoutSubstrateRuntimeIsNotTracked() {
        let chain = ChainModelGenerator.generatePoolsChain(
            nativeStakings: [.nominationPools],
            hasSubstrateRuntime: false
        )

        XCTAssertTrue(chain.chainAssetsWithExternalBalances().isEmpty)
    }

    // the tracked tokens, the services of a balance provider and its identity all come from this one answer
    func testExternalBalanceSourcesOfToken() {
        let plain = ChainModelGenerator.generatePoolsChain(secondaryStakings: [.subtensor])
        let withCrowdloans = ChainModelGenerator.generatePoolsChain(hasCrowdloans: true)
        let lightWithCrowdloans = ChainModelGenerator.generatePoolsChain(syncMode: .light, hasCrowdloans: true)

        XCTAssertEqual(plain.nativePoolsChainAsset.externalBalanceSources, .nominationPools)
        XCTAssertEqual(plain.secondaryPoolsChainAsset.externalBalanceSources, .subtensorStaking)
        XCTAssertEqual(withCrowdloans.nativePoolsChainAsset.externalBalanceSources, [.nominationPools, .crowdloans])
        XCTAssertEqual(withCrowdloans.secondaryPoolsChainAsset.externalBalanceSources, [])
        XCTAssertEqual(lightWithCrowdloans.nativePoolsChainAsset.externalBalanceSources, .crowdloans)

        XCTAssertEqual(
            Set(plain.chainAssetsWithExternalBalances()),
            [plain.nativePoolsChainAsset, plain.secondaryPoolsChainAsset]
        )
    }

    // asking the registry for the runtime of a light sync chain would switch it to full sync
    func testChainWithoutSyncedRuntimeIsNotTracked() {
        let light = ChainModelGenerator.generatePoolsChain(nativeStakings: [.nominationPools], syncMode: .light)
        let disabled = ChainModelGenerator.generatePoolsChain(nativeStakings: [.nominationPools], syncMode: .disabled)

        XCTAssertTrue(light.chainAssetsWithExternalBalances().isEmpty)
        XCTAssertTrue(disabled.chainAssetsWithExternalBalances().isEmpty)

        XCTAssertEqual(
            light.updatingSyncMode(for: .full).chainAssetsWithExternalBalances().map(\.chainAssetId),
            [light.nativePoolsChainAsset.chainAssetId]
        )
    }
}
