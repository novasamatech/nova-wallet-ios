# Staking

`novawallet/Modules/Staking/` is the largest feature area. It supports four staking mechanisms
behind one dashboard, so almost every change needs to answer "which staking type does this apply
to?".

## Staking Types

| Type                  | Chains                   | Shared state                    | Modules                       |
|-----------------------|--------------------------|---------------------------------|-------------------------------|
| Relaychain (direct)   | Polkadot, Kusama, …      | `RelaychainStakingSharedState`  | `StakingMain/Relaychain`, `SelectValidatorsFlow` |
| Nomination pools      | Relaychain + AssetHub    | `NPoolsStakingSharedState`      | `NominationPools/`            |
| Parachain (collators) | Moonbeam, Turing, …      | `ParachainStakingSharedState`   | `Parachain/`, `CollatorStaking` |
| Mythos                | Mythos                   | `MythosStakingSharedState`      | `Mythos/`                     |

`StakingType` and `Multistaking.ChainAssetOption` identify the option the user picked;
`RelayStkConsensusType` distinguishes Babe vs. Aura-based relaychains (affects era/time maths).

## Shared State

`StakingSharedStateFactory` builds a per-option bundle of long-lived services:

```swift
func createRelaychain(for stakingOption: Multistaking.ChainAssetOption) throws -> RelaychainStakingSharedStateProtocol
func createNominationPools(for chainAsset: ChainAsset, consensus: RelayStkConsensusType) throws -> NPoolsStakingSharedStateProtocol
func createParachain(for stakingOption: Multistaking.ChainAssetOption) throws -> ParachainStakingSharedStateProtocol
func createStartRelaychainStaking(for chainAsset: ChainAsset, consensus:selectedStakingType:) throws -> RelaychainStartStakingStateProtocol
func createMythosStaking(for stakingOption: Multistaking.ChainAssetOption) throws -> MythosStakingSharedStateProtocol
```

A relaychain shared state carries:

- `globalRemoteSubscriptionService` — era, validator count, min bond, etc.
- `accountRemoteSubscriptionService` — the user's ledger/nominations/controller
- `eraValidatorService` — the current era's validator set (`EraValidatorsService`)
- `rewardCalculatorService` — APY engine (`RewardCalculatorService`)
- `timeModel` — `StakingTimeModel` (era duration, unstaking duration)
- `localSubscriptionFactory` — CoreData-backed staking providers
- `proxySubscriptionFactory` — proxy wallets for staking operations

The shared state is created **once per flow** in the entry ViewFactory and passed down. Screens call
`setup(for:)`/`throttle()` on it at flow boundaries, never per screen.

## Multistaking (Dashboard)

`Common/Services/Multistaking/` aggregates every staking position across all chains for the selected
wallet:

- `MultistakingSyncService` fans out to per-type update services (`RelaychainMultistakingUpdateService`,
  `PoolsMultistakingUpdateService`, `ParachainMultistakingUpdateService`,
  `MythosMultistakingUpdateService`, `OffchainMultistakingUpdateService`).
- Results are written into CoreData as `StakingDashboardItem`s and read by
  `Modules/Staking/Dashboard` through `StakingDashboardProviderFactory`.
- The off-chain part comes from the multistaking API (`GlobalConfig.multiStakingApiUrl`, Subquery).

When adding a new staking mechanism you must add: a shared state, an update service registered in
`MultistakingSyncServiceFactory`, a CoreData mapper (`StakingDashboard*Mapper`), and dashboard view
model support. `CDStakingDashboardItem` columns stay generic: card data only one staking type needs
goes into its single optional `typeDetails` attribute as an encoded `Codable` value (TAO stores
`Multistaking.DashboardItemSubtensorDetails` there), never into new type-specific columns.

## Rewards & APY

`Modules/Staking/Services/RewardCalculatorService/`:

- `RelayChain/` — inflation-based APY. `PolkadotRewardEngine` /
  `PolkadotInflationPredictionFactory` / `PolkadotStakersRewardFactory` derive the APY from the
  staking pallet's era reward allocation; `RewardCalculatorParamsServiceFactory` picks the engine per
  chain.
- Parachain and Mythos have their own engines under the same directory.
- `PayoutRewardsService` (`Common/Services/PayoutRewardsService/`) computes claimable payouts;
  `StakingRewardPayouts` / `StakingPayoutConfirmation` drive the UI.

APY maths is covered by unit tests (`novawalletTests/Modules/Staking/RewardCalculator/`) and
integration tests (`novawalletIntegrationTests/CalculatorServiceTests.swift`,
`NominationPoolsApyTests.swift`). **Any change to reward maths must update those tests.**

## Era & Time Model

`Modules/Staking/Operations/`:

- `StakingDuration/` — `BabeStakingDurationFactory`, `AuraStakingDurationFactory` produce era/epoch
  durations from runtime constants.
- `UnstakingDuration/` — `UnstakingDurationOperationFactory` computes the unbonding period, which
  differs between direct staking and pools and between consensus types.
- `EraCountdownOperationFactory` (`Common/Operation/`) drives "next era in …" countdowns.
- `BlockTimeEstimationService` (`Common/Substrate/BlockTime/`) estimates block time where it is not a
  constant.

Never hardcode era counts or block times — always derive them through these factories.

## Validator / Collator Selection

`SelectValidatorsFlow/` implements recommended + custom selection, filtering, and the confirm screen.
`PreferredValidatorsProvider` pulls the curated list from `ApplicationConfig.preferredValidatorsURL`.
`EraValidatorsService` supplies the on-chain set; paged fetching lives in
`EraStakersPagedSearchOperationFactory` (see the integration test of the same name).

## Operations Catalogue

| Flow                     | Modules                                                              |
|--------------------------|----------------------------------------------------------------------|
| Start staking            | `StartStakingInfo`, `StartStakingConfirm`, `StakingSetupAmount`, `StakingType` |
| Bond more / unbond       | `StakingBondMore*`, `StakingUnbondSetup`, `StakingUnbondConfirm`, `StakingRedeem` |
| Rebond / rebag           | `StakingRebondSetup`, `StakingRebondConfirmation`, `StakingRebagConfirm` |
| Reward destination       | `StakingRewardDestinationSetup`, `StakingRewardDestConfirm`          |
| Payouts                  | `StakingRewardPayouts`, `StakingPayoutConfirmation`, `StakingRewardDetails` |
| Controller account       | `ControllerAccount`, `ControllerAccountConfirmation`                 |
| Proxy staking            | `StakingProxy`                                                       |
| Pools                    | `NominationPools/*`                                                  |
| Discovery                | `StakingMoreOptions`, `Dashboard`                                    |

Calls are built from `Common/Substrate/Calls/Staking`, `.../NominationPools`,
`.../ParachainStaking`, `.../MythosStaking`, `.../BagList`.

## Pool Stake Outside the Staking Section

The `staking` list of the network config decides only what the Staking section offers (dashboard,
start staking, staking links). Two things outside it follow the chain's **runtime** instead, so that
removing `nomination-pools` from the config never hides a member's funds:

- the pool stake counted in a token's balance — `PooledBalanceUpdatingService`, which keeps the
  `nominationPools` external balance row;
- pool rewards and slashes in a token's history, and hiding transfers from pool accounts —
  `AssetHistoryFacade`, `PoolStakingHistoryFiltersProvider`.

Both use one condition: `ChainAsset.canHaveNominationPools` (the native token of a chain whose
runtime is synced) and then `NominationPools.isSupported(by:)` on that chain's coder factory. A chain
in light sync is skipped on purpose — `ChainRegistry.getRuntimeProvider(for:)` switches it to full
sync. Do not bring `hasPoolStaking` back into these paths.

The history never waits for the runtime and never fails because of it. Both history consumers ask
`PoolsRuntimeOperationFactory` (`Modules/TransactionHistory/Service/`), which answers "no pools"
while the provider has no snapshot (`hasSnapshot`) or the coder factory request fails; then the
history is requested without pool operations and no transfers are hidden. The answer is taken again
when it can change: the remote request asks on every page, and `TransactionHistoryInteractor`
rebuilds the local filters on `RuntimeCoderCreated` of the token's chain — the presenter applies a
new filter to every operation it already shows. A history source whose schema has no `poolReward`
refuses the whole request; `SubqueryHistoryOperationFactory` answers that refusal alone with one
request without pool rewards.

Which external balances a token has is one value, `ExternalBalanceSources`
(`ChainModel.externalBalanceSources(for:)`: nomination pools, crowdloans, Bittensor staking). The
tracked tokens of the Assets list, the guards of the three sync service factories and the cache key
of a balance provider are all derived from it, so a change of any source while the app runs gives
the token a new provider with the right services. A balance provider stops its services with
`throttle()`, never with `stopSyncUp()`.

A screen keeps the `ChainAsset` it was opened with, and its sync mode can be out of date: a network
gets from light to full sync for other reasons while the screen is open. So the condition is never
read from that copy alone. `PoolsRuntimeOperationFactory` takes the chain from
`chainRegistry.getChain(for:)` (it does not switch the sync mode) on every question, and a token
page opened on a light sync network watches its chain until it is in full sync and then renews its
external balance subscription (`AssetDetailsInteractor+ExternalBalances.swift`).

## Hard Rules

1. **Branch on staking type explicitly.** A change to "staking" that only touches the relaychain path
   is incomplete — check pools, parachain, and Mythos, or state why they are unaffected.
2. **Shared state is created once per flow.** Do not build services in a leaf screen's ViewFactory.
3. **Durations, eras, and APY come from runtime data**, never constants.
4. **Reward-maths changes require test updates** in both unit and integration suites.
5. **Dashboard items are derived data.** Write them only from the multistaking update services.
6. Presenters share behaviour through base classes/protocols per staking type
   (`RelaychainConsensusStateDepending`, base setup/confirm presenters) — extend those rather than
   copy-pasting a sibling flow.

## Related

- architecture/data-flow.md — staking local/remote subscriptions
- architecture/transactions.md — submitting staking extrinsics with the splitter
- code/testing.md — where staking tests and mocks live
