// Analytics capture kit, worked example: the staking seams pilot. Applied by bin/apply.sh --examples.

import BigInt
import Foundation
@testable import novawallet

enum HarnessFixture {
    static let precision: UInt16 = 9
    static let tao: Balance = 1_000_000_000
    static let netuid: UInt16 = 7
    static let spot: Balance = 50_000_000
    static let movedSpot: Balance = 51_000_000
    static let secondMovedSpot: Balance = 52_000_000
    static let freshSpot: Balance = 50_100_000
    static let sellMovedSpot: Balance = 49_000_000
    static let sellFallenSpot: Balance = 47_000_000
    static let sellRaisedSpot: Balance = 52_000_000
    static let tolerance = BigRational(numerator: 5, denominator: 1000)
    static let wideTolerance = BigRational(numerator: 3, denominator: 100)
    static let novaFeeRate = BigRational(numerator: 3, denominator: 1000)
    static let existentialDeposit: Balance = 500
    static let feeAmount: Balance = 1_000_000

    static let accountId = Data(repeating: 1, count: 32)
    static let validatorA = Data(repeating: 2, count: 32)
    static let validatorB = Data(repeating: 3, count: 32)
    static let beneficiary = Data(repeating: 9, count: 32)

    static let networkError = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
    static let serverError = BittensorApiError.unavailable(code: nil, requestId: nil)

    static let asset = AssetModel(
        assetId: 0,
        icon: nil,
        name: "Harness",
        symbol: "TAO",
        precision: precision,
        priceId: nil,
        stakings: nil,
        type: nil,
        typeExtras: nil,
        buyProviders: nil,
        sellProviders: nil,
        source: .remote
    )

    static let chain = ChainModel(
        chainId: "harness",
        parentId: nil,
        name: "Harness",
        assets: [asset],
        nodes: [],
        nodeSwitchStrategy: .roundRobin,
        addressPrefix: 42,
        legacyAddressPrefix: nil,
        types: nil,
        icon: nil,
        options: nil,
        externalApis: nil,
        explorers: nil,
        order: 0,
        additional: nil,
        syncMode: .full,
        source: .remote,
        connectionMode: .autoBalanced
    )

    static let chainAsset = ChainAsset(chain: chain, asset: asset)

    static let price = PriceData(identifier: "harness", price: "100", dayChange: nil, currencyId: Currency.usd.id)

    static let fee = ExtrinsicFee(amount: feeAmount, payer: nil, weight: .init(refTime: 1, proofSize: 0))

    static let restrictions = RelaychainStakingRestrictions(
        minJoinStake: tao,
        minRewardableStake: nil,
        allowsNewStakers: true
    )

    static let preparedValidators = PreparedValidators(
        targets: [],
        maxTargets: 16,
        electedAndPrefValidators: ElectedAndPrefValidators(
            allElectedValidators: [],
            notExcludedElectedValidators: [],
            preferredValidators: []
        ),
        recommendedValidators: []
    )

    static let selectedPool = NominationPools.SelectedPool(
        poolId: 1,
        bondedAccountId: Data(repeating: 4, count: 32),
        metadata: nil,
        maxApy: nil
    )

    static var submittedModel: ExtrinsicSubmittedModel {
        ExtrinsicSubmittedModel(txHash: "0x01", sender: .current(account().chainAccount))
    }

    static let subnetInfo = SubtensorPallet.DynamicInfo(netuid: netuid, taoInEmission: 0, networkRegisteredAt: 100)
    static let subnetTarget = SubtensorStakeTarget.subnet(info: subnetInfo, price: spot)
    static let subnetRef = subnetTarget.subnetRef
    static let rootRef = SubtensorStakeTarget.root.subnetRef

    static let subnetsInfo = SubtensorSubnetsInfo(subnets: [subnetInfo], prices: [netuid: spot], subtokenEnabled: [netuid])
    static let emptySubnetsInfo = SubtensorSubnetsInfo(subnets: [], prices: [:], subtokenEnabled: [])
    static let quickPickSnapshot = SubtensorQuickPickSnapshot(ref: subnetRef, info: subnetsInfo)

    static func account(_ type: MetaAccountModelType = .secrets) -> MetaChainAccountResponse {
        let chainAccount = ChainAccountResponse(
            metaId: "harness",
            chainId: chain.chainId,
            accountId: accountId,
            publicKey: accountId,
            name: "Harness",
            cryptoType: .sr25519,
            addressPrefix: chain.addressPrefix,
            isEthereumBased: false,
            isChainAccount: false,
            type: type
        )

        return MetaChainAccountResponse(
            metaId: "harness",
            substrateAccountId: accountId,
            ethereumAccountId: nil,
            walletIdenticonData: nil,
            delegationId: nil,
            chainAccount: chainAccount
        )
    }

    static func balance(_ free: Balance) -> AssetBalance {
        AssetBalance(
            chainAssetId: chainAsset.chainAssetId,
            accountId: accountId,
            freeInPlank: free,
            reservedInPlank: 0,
            frozenInPlank: 0,
            edCountMode: .basedOnFree,
            transferrableMode: .regular,
            blocked: false
        )
    }

    static func preflight(
        minStake: Balance = 500_000,
        unlockInterval: UInt64 = 0,
        lastStakeBlock: UInt64? = nil
    ) -> SubtensorPreflight {
        SubtensorPreflight(
            hotkeyExists: true,
            subnetExists: true,
            subtokenEnabled: true,
            hasColdkeySwapAnnouncement: false,
            isSafeModeActive: false,
            rootStakeUnlockInterval: unlockInterval,
            lastStakeBlock: lastStakeBlock,
            minStake: minStake,
            effectiveNominatorMinStake: 2_000_000,
            blockTime: 12000,
            hotkeyOwner: nil
        )
    }

    static func validatorItem(_ hotkey: AccountId, netuid: UInt16) -> SubtensorValidatorDirectoryItem {
        SubtensorValidatorDirectoryItem(hotkey: hotkey, netuid: netuid, name: "Harness")
    }

    static func confirmValidator(_ hotkey: AccountId) -> SubtensorConfirmValidator {
        let address = (try? hotkey.toAddress(using: chain.chainFormat)) ?? ""

        return SubtensorConfirmValidator(
            hotkey: hotkey,
            display: DisplayAddress(address: address, username: "Harness"),
            annualRate: nil
        )
    }
}
