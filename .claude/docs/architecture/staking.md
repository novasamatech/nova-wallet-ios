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
  `PoolOperationsHistoryMode`, `AssetHistoryFacade`, `PoolStakingHistoryFiltersProvider`.

Both use one condition: `ChainModel.canHaveNominationPools(for:)` (the native token of a chain whose
runtime is synced) and then `NominationPools.isSupported(by:)` on that chain's coder factory. A chain
in light sync is skipped on purpose — `ChainRegistry.getRuntimeProvider(for:)` switches it to full
sync. Do not bring `hasPoolStaking` back into these paths.

`PooledBalanceUpdatingService` asks the runtime again on every `RuntimeCoderCreated` of its chain and
restarts its subscriptions when what they depend on changed (`RuntimeFeatures`: the pools pallet and
the `DelegatedStaking` pallet, whose part of the stake is subscribed separately). The subscriptions
are made from those same values, never from another look at the runtime.

### Pool operations in a token's history

A payout of a pool is listed as a reward only in a history requested with pool rewards
(`poolReward`); in any other history the transfer from the pool's account is its only record. A
payout must never be missing from a list that includes rewards, not even for a moment.

One object per open history holds the decision, `PoolOperationsHistoryMode`
(`Modules/TransactionHistory/Service/`), and both sides read it, so they cannot disagree:

- the request — `SubqueryHistoryOperationFactory` reads `requestsPoolRewards` once per page request
  (through `SubqueryPoolRewardsPolicyProtocol`);
- the filter — `TransactionHistoryPoolTransfersFilter` reads `hidesPoolTransfers` on every check, so
  it follows the mode at once. `PoolStakingHistoryFiltersProvider` only derives the pool accounts
  from the runtime.

What `hidesPoolTransfers` answers on a network whose runtime has pools:

| List (filter of the user) | Transfers of pool accounts |
| --- | --- |
| includes rewards (All, Rewards, any mix with rewards) | hidden only after pool operations are in the list — see "confirmation" below |
| excludes rewards (Transfers, ...) | hidden at once; such a list shows no payout of a pool at all, as before the pool history followed the runtime |
| any, after the source refused `poolReward` | never hidden |

Without pools in the runtime nothing is hidden. The second row is a product decision: a filter chosen
by the user stays as it was, so a list that leaves rewards and slashes out lists a pool payout
neither as a reward nor as a transfer (spec `pool-staking-balance`, decision of 2026-12-02; "Filter
chosen by the user" in its `pool-history.md`). Do not change that row without a new decision.

**Confirmation** that pool operations are in the list comes from two places only, and the interactor
passes both to `confirmPoolOperationsShown()`:

- a page of the history source. Every fetcher states where its changes come from
  (`TransactionHistoryChangesOrigin` in `didReceiveHistoryChanges(_:changes:origin:)`):
  - `TransactionHistoryHybridFetcher` (filter All, network with a history source) reports `.source`
    once, for the first page: it hands over what that page changed in the storage before it reports
    that the request is over. Its inner remote fetcher reports the next pages;
  - `TransactionHistoryRemoteFetcher` (any other filter) reports `.source` for every page, the first
    one and the next ones;
  - `TransactionHistoryLocalFetcher` (stored operations; the only fetcher of a network without a
    history source) reports `.storage` always. It requests nothing, so it never confirms by itself.

  A page counts only while the mode says that such a request asks for pool rewards. Every change of
  that answer replaces the fetcher, so a page is always of the current kind;
- a pool operation among the operations kept in the storage (not identified by its extrinsic hash):
  a first page requested without pool rewards would have removed it. This holds after the history
  was requested again too, because a replaced request cannot write any more: the hybrid fetcher
  stops its `TransactionHistorySyncService` when it is released, and that service hands its write to
  the storage under the lock that stopping takes. The storage works in the order it is asked, so a
  write of the previous request is either ahead of everything the next request reads and writes, or
  it never happens.

The confirmation is dropped whenever the list starts anew: the runtime answer changed, or the user
picked a filter (`startList(for:)`).

`TransactionHistoryInteractor` drives the mode:

- It asks `PoolsRuntimeOperationFactory` whether the network has pools before the first request and
  on every `RuntimeCoderCreated` of the token's chain. That factory never waits: it answers "no
  pools" while the provider has no snapshot (`hasSnapshot`) or the coder factory request fails, so
  the history never waits for the runtime and never fails because of it.
- When the answer changes while the history is open, the history is requested again from the first
  page, once per change and with the filter the user has. The presenter keeps its list
  (`didReceiveHistoryRestart()`) and drops what only the previous request had brought, its next pages, when
  the first page of the new request arrives (`didReceiveFirstPageOfRestartedHistory()`).
- The mode is confirmed before a batch is handed to the presenter, so the list draws the batch once,
  with the transfers already hidden. Only for an empty batch, which makes the presenter draw
  nothing, the filters are built again to make it apply the mode.
- A runtime upgrade on a network that already had pools changes nothing in what is requested; the
  filters are built again, since the pool accounts come from the runtime.

A history source whose schema has no `poolReward` refuses the whole request (HTTP 400 with
`GRAPHQL_VALIDATION_FAILED` naming the field). `SubqueryHistoryOperationFactory` answers that refusal
alone with one request without pool rewards and reports it to the mode, which remembers it for as
long as the history is open, logs it once with the chain, requests the next pages without pool
rewards and keeps the transfers listed.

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
external balance subscription (`AssetDetailsInteractor+ExternalBalances.swift`). The registry keeps
a subscriber until `chainsUnsubscribe`, a deallocated one included, so the page watches only while
it is shown: the view controller reports `viewDidAppear` / `viewDidDisappear` through the presenter
(`becomeActive()` / `becomeInactive()`), and a new subscriber is handed the current chains at once.

A service returned by an `ExternalAssetBalanceServiceFactoryProtocol` must release its subscriptions
in `deactivate()`: `throttle()` calls `stopSyncUp()` only while a sync is in progress.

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
