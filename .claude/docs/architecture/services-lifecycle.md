# Services & App Lifecycle

## Launch Sequence

```
AppDelegate.didFinishLaunching
  └─ UNUserNotificationCenter.delegate = self       (must happen before returning)

SceneDelegate.scene(_:willConnectTo:options:) → AppDelegate.connectWindow(to:)
  ├─ NovaWindow + RootPresenterFactory.createPresenter(with:)
  │    └─ RootInteractor.setup()
  │         ├─ run migrators (SerialMigrator: shared settings, user DB, substrate DB)
  │         ├─ SecurityLayerService.shared.interactor      (pincode/biometry gate)
  │         ├─ ChainRegistryFacade.sharedRegistry          (starts chain + runtime sync)
  │         └─ decide onboarding vs. main flow
  ├─ presenter.loadOnLaunch()
  ├─ URLHandlingServiceFacade.shared.configure()   (after Root wired dependencies)
  ├─ markAppFirstTimeLaunchIfNeeded()
  └─ queue the launch notification and links
```

The app supports one window scene. On reconnection the app delegate reattaches the existing
window without rerunning Root or migrations. Use `UIApplication.shared.novaWindow` for the
wallet window even when a temporary system window has key status.

`SceneActionQueue` waits for both scene activation and the security layer's inactivity check.
It holds navigation while a modal PIN is visible. Successful dismissal resumes delivery.
Cancellation and backgrounding discard waiting scene actions without cancelling other services'
work. Root PIN and onboarding flows still use each handler's existing pending-route behavior.

`RootPresenterFactory` is the composition root: migrations, keychain, `SettingsManager`,
`SelectedWalletSettings`, `EventCenter`, and the chain registry closure are all resolved there.
Anything that must run before the first screen belongs in `RootInteractor`, not in `AppDelegate`.

The app skips all of this when launched with the `-UNITTEST` argument (`EnviromentVariables.isUnitTesting`).

## Service Protocols

Three protocols describe service lifetimes; pick the one that matches:

```swift
protocol ApplicationServiceProtocol {          // long-lived, started/stopped with the session
    func setup()
    func throttle()
}

protocol SyncServiceProtocol {                 // pull-based sync with retry (BaseSyncService)
    func getIsSyncing() -> Bool
    func getIsActive() -> Bool
    func syncUp(afterDelay: TimeInterval, ignoreIfSyncing: Bool)
    func stopSyncUp()
    func setup()
}

protocol PreSyncServiceProtocol {              // must complete before the main flow starts
    func setup() -> CompoundOperationWrapper<Void>
    func throttle()
}
```

- `BaseSyncService` (`Common/Services/BaseSyncService.swift`) is the base class for background
  syncers. Subclasses override `performSyncUp()` / `stopSyncUp()`; the base handles the
  `isSyncing`/`isActive` flags, the `NSLock`, and exponential retry via `ExponentialReconnection`.
- `ObservableSyncService` / `ObservableSubscriptionSyncService` add observable state on top for
  screens that show sync progress.
- `PreSyncServiceCoordinator` runs services whose result gates the UI (currently
  `AHMInfoPreSyncService`) and returns a wrapper the caller can await before showing content.

## ServiceCoordinator

`Common/Services/ServiceCoordinators/ServiceCoordinator.swift` is the aggregate of everything that
runs for the *selected wallet*. It conforms to `ApplicationServiceProtocol`, so `setup()`/`throttle()`
fan out to every child service.

Current members:

| Service                                | Purpose                                              |
|----------------------------------------|------------------------------------------------------|
| `substrateBalancesService`             | Substrate asset balance subscriptions                |
| `hydrationEvmBalancesService`          | ORML/EVM balances on Hydration                       |
| `evmAssetsService`, `evmNativeService` | ERC-20 and native EVM balances + tx history          |
| `equilibriumService`                   | Equilibrium's non-standard balance model             |
| `githubPhishingService`                | Phishing address list sync                           |
| `delegatedAccountSyncService`          | Discovers proxy/multisig wallets on chain            |
| `walletNotificationService`            | In-app notification badges for delegated wallets     |
| `syncModeUpdateService`                | Adjusts per-chain sync mode for the selected wallet  |
| `dappMediator`                         | DApp interaction (see architecture/dapp-walletconnect.md) |
| `pushNotificationsFacade`              | Push registration and wallet/topic sync              |
| `pendingMultisigSyncService`           | Pending multisig operations                          |

Three wallet-lifecycle hooks exist and must be kept consistent when adding a service:

```swift
func updateOnWalletSelectionChange()          // user switched wallet -> update(selectedMetaAccount:)
func updateOnWalletChange(for source: WalletsChangeSource)  // wallet added/edited
func updateOnWalletRemove()
```

`ServiceCoordinator.createDefault(for:)` is the factory. When you add a service:

1. Add the stored property + init parameter (**non-optional** if it always exists).
2. Wire it into `setup()` and `throttle()` — both, always.
3. Decide whether it needs `update(selectedMetaAccount:)` and add it to
   `updateOnWalletSelectionChange()`.
4. Construct it in `createDefault(for:)` using the shared facades, not new instances.

## Shared Facades & Singletons

These are the sanctioned singletons. Depend on the **protocol**, inject from the ViewFactory, and
never reach for `.shared` inside a Presenter/Interactor method body.

| Facade                                        | Provides                                     |
|-----------------------------------------------|----------------------------------------------|
| `ChainRegistryFacade.sharedRegistry`          | Chains, connections, runtime providers       |
| `SubstrateDataStorageFacade.shared`           | Blockchain-derived CoreData store            |
| `UserDataStorageFacade.shared`                | Wallets/user CoreData store                  |
| `SettingsManager.shared`                      | UserDefaults-backed settings                 |
| `SelectedWalletSettings.shared`               | Currently selected `MetaAccountModel`        |
| `OperationManagerFacade.*`                    | Named `OperationQueue`s (see code/concurrency.md) |
| `EventCenter.shared`                          | In-app event bus                             |
| `LocalizationManager.shared`                  | Current locale + change notifications        |
| `Logger.shared`                               | SwiftyBeaver-backed logger                   |
| `WalletServiceFacade.*`                       | Shared remote subscription services          |
| `AppearanceFacade.shared`                     | Icon/appearance preferences                  |
| `PushNotificationsServiceFacade.shared`       | Push registration and sync                   |
| `NovaAuthFacade.shared`                       | One installation/current bearer shared by analytics and Bittensor |
| `SubtensorProcessServices.shared`             | Bittensor backend API + response cache, subnet config, markets, cost basis, catalogue, one TAO stake-state source per account |
| `TransactionTrackingFacade.shared`            | One watch per submitted EVM transaction; resolves its history rows; process lifetime, never throttled; keeps up to ≈ 30 s of background time while a transaction sent in the last `waitBudget` is pending |
| `ApplicationConfig.shared`                    | Static URLs, emails, deep-link scheme        |
| `URLHandlingServiceFacade.shared`             | Deep link / universal link dispatch          |
| `AnalyticsFacadeFactory.createDefault()`      | Consent-gated analytics; owned by Root       |

`AnalyticsServiceFacade` lives in the `NovaAnalytics` package and takes an
`AnalyticsConfiguration`, so the singleton and the build-flag gating are the app's:
`AnalyticsFacadeFactory` is the only place that holds the instance. It is set up by
`RootInteractor.setup()` — after `runMigrators()` and
before `walletSettings.setup` — and deliberately *not* by `ServiceCoordinator`, which runs only
after the pincode gate. Sessions and `app_opened` must be recorded on every launch, including
one the user abandons at the pincode screen. Nothing is persisted or sent without consent.
An initial foreground notification preserves the session started by setup. An explicit start
after consent resets the timestamp so duration excludes the time before consent.

## Per-Feature Shared State

Flows that span several screens create a "shared state" object once and pass it down through
ViewFactories rather than re-creating services per screen:

- `StakingSharedStateFactory` → `RelaychainStakingSharedState`, `NPoolsStakingSharedState`,
  `ParachainStakingSharedState`, `MythosStakingSharedState`, `RelaychainStartStakingState`
- `GovernanceSharedState` — referenda observable state, subscription factories, block time service,
  SwipeGov service
- `CrowdloanSharedState`

A shared state exposes `setup(for:)`/`throttle()`-style methods that start its per-chain services
once. Entering the flow starts them; leaving stops them. Never call `setup()` on a shared service
from an individual screen's Interactor without a matching `throttle()`.

## Configuration

- `ApplicationConfig` (`Common/Configs/ApplicationConfigs.swift`) — compile-time constants: URLs,
  support email, deep-link scheme/host, remote list endpoints, cache paths. **All new URLs and
  endpoints go here**, never inline in a module.
- `GlobalConfig` (`Common/GlobalConfig/`) — a small `Decodable` fetched at runtime
  (`multiStakingApiUrl`, `multisigsApiUrl`, `proxyApiUrl`) via `GlobalConfigProvider`.
- `CIKeys.generated.swift` — third-party API keys injected by Sourcery at build time. Never commit
  real values into source; add the key to `Scripts/inject-keys.sh` and the CI secret store.

## Hard Rules

1. **Every `setup()` has a matching `throttle()`.** Services that only start leak subscriptions and
   keep chain connections alive.
2. **Services are non-optional dependencies.** If a coordinator always needs it, don't make it `?`.
3. **Inject protocols, not concrete types**, even for singleton-backed services — this is what makes
   modules testable with Cuckoo mocks.
4. **No business logic in `AppDelegate`.** It only wires the window, the push delegate, URL
   handling, and orientation.
5. **Feature flags gate behaviour at the factory level.** Use `#if F_RELEASE` / `#if F_DEV` where the
   service is *created* (as `DelegatedAccountSyncService`'s wallet filter does), not with early
   returns inside the service's methods.

## Shared backend authentication

`NovaAuthFacade.shared` owns the one `NovaAuth` client. Analytics receives it through the
facade's own `AnalyticsAuthProvidingProtocol` conformance, and `BittensorAuthorizedTransport`
receives the same owner. Config is fetched once per process and the
facade memoises the first adopted endpoint, so a later fetch cannot reactivate a previous origin.
Origin adoption fences prior work; the Bittensor store clears its seeds once a different auth
scope is admitted.
Analytics consent/erasure and wallet changes never reset this authentication owner. Host activation
authorizes ordinary later demand to bootstrap after accepted origin changes and legacy-reset repair;
activation itself creates no key and sends no auth request. This explicitly replaces the
profile-3 protocol's user-driven re-creation wording. Requests carry a demand intent that only gates re-registration after a refusal.
Failed auth completes the caller operation; Bittensor owns its retry/presentation and Analytics
retains batches silently for its normal later flushes, checking consent before each send/replay.

The cost basis keeps no ledger of its own: its seed is peeked from the store's `operations/search`
pages, an own trade drops those pages and blocks the seed for 300 s, and the next open refetches.
Max APY keeps no result of its own and relies on the store's max-age: the dashboard asks again on every
`performSyncUp()`, `refreshOffchain()` and `refreshMaxApy()` (the dashboard appearing, or the landing posting
`SubtensorMaxApyFetched` after its own fetch), and on a stake-state change only while the account holds no TAO stake. For an account without TAO stake the
updater keeps its sync flag on until the first answer, so the "Earn up to" row loads instead of blanking. Local calculations do not require a separate auth request.
`activate(origin:)` itself replaces the context, with a new generation and owed bearer deletion,
when the stored origin differs or the stored state is corrupt, so the facade's first endpoint
already carries the current context. Failed adoption leaves no endpoint, and the next demand
adopts again.
First activation with no prior installation does not itself invalidate a context.

Each issuance flight attempts at most one new key generation. A lost key is retired and replaced
by one fresh UUID/key within the same flight; any other unusable identity is retired and that
flight fails, and a later independent demand may replace it after short auth backoff.
Ordinary proof/policy refusal preserves an existing binding. Pending unknown-client probes keep
the same UUID/key within the same-boot 120-second uncertainty window and persist send backoff.
Only 429 and explicit 503 attestation_unavailable apply shared auth-origin protection; ordinary
business errors are returned to their domain. Legacy optional quotas/long-delay fields are ignored.

The memory context fence advances before persistence; a failed save cannot roll it back.
Staged writes and owed token deletion retry on activation and on the next demand, and block
admission until repaired.

Auth composition needs neither an App Group container nor a shared Keychain access group: the
bearer sits in the app's default Keychain group. A refused registration keeps the client ID and
drops only the key; background demands wait out a persisted refusal delay while user-driven
demands re-register at once. The host uses `SettingsManager.shared` set/read-back. Its cached read-back cannot establish
durable persistence or detect every refused disk write. There is no extra commit API.
