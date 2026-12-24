# Project Layout — Where Does It Belong?

One Xcode project plus four local SPM packages under `Packages/`. The structural boundaries
are `Common/` (shared) vs. `Modules/` (features) inside the app target, and the package
boundary outside it. Placing code correctly is the most common review question.

## Local Packages

| The code knows about…                                                    | It belongs in    |
|----------------------------------------------------------------------------|-------------------|
| Analytics events, the queue, consent, the uploader                         | `Packages/NovaAnalytics` |
| Shared authentication, DeviceCheck, bearer issuance                             | `Packages/NovaAuth` |
| Operation combining, longrun primitives, `CompoundOperationWrapper` helpers | `Packages/NovaOperationSupport` |
| The `@ModuleSeam` macro and `ModuleSeamScope` (no analytics, app target only) | `Packages/NovaModuleSeam` |

`Packages/NovaOperationSupport` is not a domain boundary like `NovaAnalytics` and `NovaAuth` — it
mirrors app code that Operation-iOS 2.1.2 does not provide (`OperationCombiningService`, the `Longrun`
primitives, `insertingHead`/`insertingTail`, `addDependency(wrapper:)`, and the
`CompoundOperationWrapper` result conveniences). Every member in it is byte-identical to its
app original; it exists only because both `NovaAuth` and `NovaAnalytics` need these
helpers, so without a shared package the repository would carry three copies of the same code.
These helpers already ship in Operation-iOS 2.5.0 — nothing needs upstreaming — but the app
can't take that version yet: `substrate-sdk-ios` 4.5.2 pins Operation-iOS with `exact: "2.1.2"`,
so SwiftPM has no overlapping version to resolve to; substrate-sdk 5.7.3 is the earliest tag
that permits 2.5.0. Delete the whole package once the substrate-sdk v5 migration lands (branch
`tech/substrate-sdk-v5`, substrate-sdk 5.10.0 + Operation-iOS 2.5.0) — do not "clean it up"
before then, and do not let it grow anything that isn't a straight port of an existing app type.

**Never `import NovaOperationSupport` from the app target.** Its `public extension
CompoundOperationWrapper` declares the same six members the app declares in
`novawallet/Common/Extension/Operation/`, so a single such import makes every one of those
call sites ambiguous app-wide — the same collision class that forced the concrete-type
shadowing in `Common/Extension/SDKLogger/Logger+SDKLogger.swift`. The app target does not
link it; `NovaAnalytics` and `NovaAuth` pull it in transitively for their own use.

**Publishing these packages is not a pure lift.** `NovaAnalytics` and `NovaAuth` both
declare `.package(path: "../NovaOperationSupport")`, so moving either into its own
`novasamatech/*` repository means either waiting for the substrate-sdk v5 migration to unblock
Operation-iOS 2.5.0 and deleting `NovaOperationSupport` first (the preferred order — it is what
the package's own README asks for), or inlining its one file into each consumer at publication
time. Publishing
`NovaOperationSupport` as a standalone repository is the option to avoid: it would ship a
package that documents its own deletion and carries a knowingly-preserved broken `cancel()`.
Until one of those happens, the three packages travel together.

Nothing in a package may reference an app type — no `ApplicationConfig`, `GlobalConfig`,
`Logger`, `UserDataStorageFacade`, `OperationManagerFacade`, `R.string` or
`ApplicationServiceProtocol`. Host dependencies arrive through `AnalyticsConfiguration` or
`NovaAuthConfiguration`. The host's `NovaAuthFacade.shared` injects the same auth owner into
analytics and Bittensor; the package owns recovery, storage and DeviceCheck. The app owns
configuration/context publication and Bittensor error presentation; `NovaAnalytics` owns
consent and normal flush scheduling, retaining auth-failed batches silently for later flushes.
Auth's only store configuration is the host-supplied Keychain service: the bearer sits under it
in the app's default Keychain access group,
and a refused registration keeps the client ID while background demands wait out a persisted
delay. Settings managers are injected
through `NovaAuthConfiguration`; set/read-back provides no durable commit acknowledgement.
Package test targets take no external test dependencies: XCTest and hand-written doubles,
never Cuckoo. (`NovaModuleSeam` tests also use `SwiftSyntaxMacrosTestSupport` from the
swift-syntax dependency the macro already has.)

## Decision Table

| The code knows about…                                        | It belongs in                                    |
|--------------------------------------------------------------|--------------------------------------------------|
| One screen only                                              | That module's folder (`Model/`, `View/`, `ViewModel/`) |
| Several screens of one feature                               | The feature's shared folder (`Modules/Staking/Model/`, `Modules/Vote/Governance/View/`) |
| Any feature, plus chain/wallet domain types                  | `Common/` (see sub-table)                        |
| Only Substrate primitives (AccountId, SCALE, hex, metadata)  | `Common/Substrate/` — or upstream `SubstrateSdk` if truly generic |
| Only Foundation/UIKit, no domain                             | `Common/Extension/Foundation/` or `Common/Extension/UIKit/` |
| Push-payload rendering                                       | `NovaPushNotificationServiceExtension/`          |

### Inside `Common/`

| Kind of code                                        | Directory                        |
|-----------------------------------------------------|----------------------------------|
| Domain model / value type                           | `Common/Model/`                  |
| Long-lived service (`setup`/`throttle`, sync)       | `Common/Services/`               |
| Local subscription factory / subscriber trait       | `Common/DataProvider/`           |
| CoreData facade, mapper, migration mapping          | `Common/Storage/`                |
| HTTP/JSON-RPC operation factory                     | `Common/Network/`                |
| Runtime calls, storage paths, SCALE types           | `Common/Substrate/`              |
| Signing, keystore tags                              | `Common/Crypto/`                 |
| Reusable UIKit component                            | `Common/View/`                   |
| Base/container view controller                      | `Common/ViewController/`         |
| Shared view model or view model factory             | `Common/ViewModel/`              |
| Wireframe mix-in (`*Presentable`) / view protocol   | `Common/Protocols/`              |
| Validator                                           | `Common/Validation/Validators/`  |
| Small utility, cache, diffing helper                | `Common/Helpers/`                |
| Type extension                                      | `Common/Extension/<Framework>/`  |
| Storage/settings/keystore migration                 | `Common/Migration/`              |
| Static config / remote config                       | `Common/Configs/`, `Common/GlobalConfig/` |

### Inside a module

```
Modules/{Feature}/{Module}/
  {Module}ViewController.swift  ViewLayout  Presenter  Interactor  Wireframe  Protocols  ViewFactory
  {Module}Analytics.swift  the analytics companion, when the screen has analytics (code/analytics.md)
  Model/      module-only models, errors, small helpers
  View/       module-only UIKit components and cells
  ViewModel/  view models + factories
```

Deeper feature areas nest one more level (`Modules/Staking/NominationPools/Unstake/Confirm/…`), with
shared feature code hoisted to `Modules/Staking/Model|View|ViewModel|Services|Operations|Validation/`.
Shared analytics helpers go in the feature's `Analytics/` folder (`Modules/Staking/Subtensor/Analytics/`)
or, when cross-feature, `Common/Services/Analytics/`.

## Promotion Rules

- **One consumer → keep it local.** A helper used by a single module stays in that module, ideally as
  a `private extension` next to its user.
- **Second consumer → hoist.** When a second module needs it, move it to the feature's shared folder;
  when a third feature needs it, move it to `Common/`.
- **Don't pre-generalize.** Do not create a `Common/` abstraction for something with one call site.
- **Moving a file is a normal part of a PR** — Xcode project membership must be updated too
  (`project.pbxproj` shows up in the diff; that is expected).

## Heuristics

- *Would this make sense in `substrate-sdk-ios`?* → it is a Substrate primitive; put it in
  `Common/Substrate/` (or propose it upstream), not in a feature.
- *Does it mention `ChainModel`, `ChainAsset`, `MetaAccountModel`?* → it is app-domain: `Common/`.
- *Does it know about a screen's state or view model?* → it is module-local, regardless of size.
- *Is it a secret, URL, or environment value?* → `ApplicationConfig` / `GlobalConfig` /
  `CIKeys.generated.swift`, never inline.

## Naming by Location

| Suffix                     | Meaning                                              |
|----------------------------|------------------------------------------------------|
| `*ViewController`, `*ViewLayout`, `*Presenter`, `*Interactor`, `*Wireframe`, `*Protocols`, `*ViewFactory` | VIPER pieces |
| `*OperationFactory`        | Returns `CompoundOperationWrapper`s                   |
| `*Service` / `*SyncService`| Long-lived, `setup()`/`throttle()` or `syncUp()`      |
| `*Factory`                 | Builds objects (`ViewModelFactory`, `RepositoryFactory`) |
| `*Facade`                  | Shared entry point over a subsystem                   |
| `*SharedState`             | Flow-scoped service bundle                            |
| `*Mapper`                  | CoreData entity ↔ model                               |
| `*Subscriber` / `*Handler` | Local subscription trait / its callbacks              |
| `*Presentable`             | Wireframe mix-in                                      |
| `*ViewModel`               | View-facing data                                      |
| `*Protocol`                | Factory, facade, service and VIPER protocols (code/naming-and-hygiene.md) |
| `*ing`                     | Small role protocol for one collaborator (`SwapSetupPrefillResolving`) |

## Generated & Vendored Files — Never Edit

| File                                   | Produced by                          |
|----------------------------------------|--------------------------------------|
| `R.generated.swift` (app + extension)  | R.swift build phase                   |
| `CIKeys.generated.swift`               | Sourcery (`Scripts/inject-keys.sh`)   |
| `novawalletTests/Mocks/ModuleMocks.swift`, `CommonMocks.swift` | Cuckoo (`Cuckoofile.toml`) |
| `novawallet/GoogleService-Info.plist`  | Copied per configuration by a build phase |

## Related

- architecture/viper.md — the module shape in detail
- code/naming-and-hygiene.md — naming and file-size rules
- code/build-and-tooling.md — codegen and build phases
