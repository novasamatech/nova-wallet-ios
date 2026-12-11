# Naming & Code Hygiene

## Lint & Format Configuration

`.swiftlint.yml`:

| Rule                | Setting                                        |
|---------------------|------------------------------------------------|
| `nesting`           | type and statement level max 3                 |
| `type_body_length`  | warning 400, error 500                          |
| `large_tuple`       | warning 6, error 7                              |
| `identifier_name`   | `id` allowed                                    |
| `switch_case_alignment` | disabled                                    |
| excluded            | `R.generated.swift`, both test targets, extension's `R.generated.swift`, `vendor/bundle` |

`.swiftformat`: `--swiftversion 5.3` (it only selects formatter rules), `--wraparguments
before-first`, `--wrapparameters before-first`, `isEmpty` enabled; `sortedImports`,
`sortedSwitchCases`, `trailingCommas`, `wrapMultilineStatementBraces` disabled.

The app compiles in Swift 5 language mode (`SWIFT_VERSION = 5.0`) with the Xcode named in
code/build-and-tooling.md, so current syntax is available and is what new code uses: `if let x {`,
`guard let x else`, and `let value = switch …` / `if …` expressions for picking a value.

Both run as Xcode build phases (skipped when `RUN_IN_CI=true`) via `Scripts/lint.sh` and
`Scripts/format.sh`, pinned through Mint.

`// swiftlint:disable` is used sparingly (~90 sites, mostly `function_body_length` on large
composition-root factories). Prefer splitting the code; if you disable, do it with
`// swiftlint:disable:next <rule>` on the narrowest scope.

## Naming

- **Factory, facade, service and VIPER protocols end with `Protocol`**
  (`BalanceViewModelFactoryFacadeProtocol`, `SwapTokenSelectPresenterProtocol`).
- **A small role protocol for one collaborator is named for its capability with `-ing`**
  (e.g. `SwapLastPairStoring`, `SwapSetupPrefillResolving`, `SwapsTabPairProviding`); the class that
  implements it drops the suffix (`SwapSetupPrefillResolver`).
- **Trait-style mix-ins read as adjectives** (`AlertPresentable`, `Localizable`, `ViewHolder`,
  `AnyProviderAutoCleaning`, `DataValidating`).
- **VIPER suffixes are mandatory and exact**: `ViewController`, `ViewLayout`, `Presenter`,
  `Interactor`, `Wireframe`, `Protocols`, `ViewFactory`.
- **Factories say what they produce**: `*OperationFactory` (operation wrappers), `*ViewModelFactory`,
  `*RepositoryFactory`, `*ServiceFactory`.
- **Methods describe intent, not mechanism**: `showConfirmation`, `refreshFee`, `syncUp`,
  `didReceive(balance:)` — not `handleData`, `doWork`, `process`.
- **Interactor→Presenter callbacks are `didReceive(...)`**, one overload per payload type.
- **No abbreviations** in names: `currentPayment`, not `p`. Single letters only as closure shorthand
  (`$0`) and generic parameters (`T`, `U`).
- Domain typealiases are used where a bare `String`/`Data` would be ambiguous: `ChainModel.Id`,
  `MetaAccountModel.Id`, `AccountId`, `AccountAddress`. Prefer them over primitives in signatures.

## Structure

- **Private methods live in a `private extension`** below the type, under a `// MARK: Private`
  comment. The main type body holds stored properties, init, and protocol conformances.
- **Protocol conformances go in their own extension** (`extension SomePresenter: SomeInteractorOutputProtocol { … }`).
- **Constants go in a nested `enum Constants`** in an extension at the bottom of the file that uses
  them (`private` unless another type reads them); no magic numbers in layout or maths.
- **Structs for data and state, classes for services and objects with identity/lifecycle.**
- **Every new class is `final`** unless it is a base class built for subclassing; test classes too.
- **Keep files under ~400 lines.** SwiftLint warns at 400 for a type body and errors at 500; large
  files are routinely flagged in review. Split by extracting view models, factories, or subviews.
- **A large type grows through `Type+Concern.swift` extension files** in the same folder
  (e.g. `SwapSetupPresenter+Inputs.swift`, `+Interactor`, `+Analytics`), each with its own
  `private extension` for helpers. Stored state those files use is internal or `private(set)`.
- **Function bodies under ~50 lines and at most ~5 parameters.** When more data is needed, group it
  into a `struct` (this is why `*Params`/`*Context`/`Settings` structs are common in the codebase).

## Comments

- **No comments by default**, `///` doc comments included; names and signatures carry the meaning.
- **Keep a comment only where the next reader would otherwise "fix" correct code**: one or two
  lines, true for every case it covers (e.g. both directions of a swap, not just one).
- **No ADR, ticket (`NW-xxxx`) or other-repository references** in code or comments.
- **Presentation files carry none** besides `// MARK:`: views, layouts, view controllers,
  presenters, view-model factories.
- Do not leave commented-out code, do not add section banners beyond `// MARK:`.
- `// TODO:` is acceptable for a pending integration, but must say what unblocks it and be greppable.

## Hygiene Checklist

- Dead code removed — unused methods, properties, imports, and `R.` references.
- No debug leftovers: no `print`, no temporary `Task`/timers, no commented experiments,
  no hardcoded test addresses.
- No unused parameters threaded through a call chain.
- **A bug is fixed with the smallest diff in the code's existing shape** — no restructuring, new
  types or persisted-key changes alongside the fix.
- **No speculative generality**: build for the data that exists (one request, not a paging loop
  nothing needs), no engines or injection seams nothing uses.
- **Reuse before adding**: search for the helper, view or string the feature's neighbours already
  use (e.g. `DAppBrowserTab.resolveUrl(for:)`, `joined(with:)`); the second copy of a block is
  extracted into a shared helper next to its siblings (e.g. `Common/Extension/UIKit`).
- All user-visible strings localized (code/localization.md).
- All colors/fonts/images via `R.`/style extensions (code/ui-uikit.md).
- All URLs and keys in `ApplicationConfig`/`GlobalConfig`/`CIKeys` (architecture/services-lifecycle.md).
- Generated files not hand-edited (code/project-layout.md).
- The diff contains no unrelated changes.

## Hard Rules

1. **Depend on protocols, inject dependencies.** Even singleton-backed services are injected through
   `init` from the ViewFactory — that is what keeps modules mockable. Analytics is the exception:
   a Presenter tracks through the `AnalyticsTracking` mix-in (`trackAnalytics(_:)`), usually in a
   `<Presenter>+Analytics.swift` extension whose `track<Event>()` methods the Presenter calls at the
   action point; an `AnalyticsAbandonTracker` is created by the Presenter itself. Never inject an
   analytics tracker.
2. **No force unwraps or `fatalError`** outside the sanctioned spots (`init?(coder:)` stubs,
   `ViewHolder.rootView`, and R.swift asset lookups where the API needs a non-optional:
   `R.color.colorX()!`, `R.image.iconX()!`). Throw a typed error instead.
3. **No `print`/`NSLog`.** Injected `LoggerProtocol` only.
4. **Nesting ≤ 3.** If you need more, extract a function or a type.
5. **Peer files travel together** — `Protocols.swift` with any layer signature change, the Cuckoo
   mock list with any new mocked protocol, existing tests with any behaviour change.

## Related

- code/project-layout.md — where a file belongs and the naming-by-location table
- code/build-and-tooling.md — how lint/format run
- review/code-checklist.md — the review form of these rules
