# Code Review Checklist

File-by-file review. For each violation note severity (blocking/major/minor), quote `file:line`, and
give a concrete fix.

## Error Handling

- [ ] No force unwraps (`!`), no `as!` — guard/throw instead; R.swift asset lookups
      (`R.color.colorX()!`, `R.image.iconX()!`) where a non-optional is needed are the exception
- [ ] An optional input falls back only with a `logger.warning` or a named state; required inputs
      propagate
- [ ] No `fatalError` outside `init?(coder:)` stubs and `ViewHolder.rootView`
- [ ] No `try?` collapsing a failure into a default; no `?? 0` on amounts
- [ ] Typed error enum per domain; `CommonError` only for infrastructure failures
- [ ] User-facing errors go through `ErrorPresentable` + `ErrorContentConvertible`, localized
- [ ] `present(error:)` return value handled with a fallback
- [ ] Cancellation is not reported as an error

**Ref:** code/error-handling.md

## Validation

- [ ] Preconditions on user actions are `DataValidating` validators, not inline `if`s
- [ ] Correct severity: `.error` aborts, `.warning` asks, `.asyncProcess` waits
- [ ] Validators reuse `BaseDataValidatorFactory` where a check already exists
- [ ] Validation runs before every submission path

**Ref:** architecture/transactions.md

## Analytics

- [ ] [Seam observers](../code/analytics.md) use the declaring protocol and correct call phase.
- [ ] Validation IDs, retries and abandonment preserve their original triggers.
- [ ] Event order, payloads and object lifetimes were checked against the baseline.
- [ ] For user-facing changes, [verify triggers and silent cases](../code/analytics.md#migrate-and-verify)
      and report analytics separately, including privacy and optional field handling.

## Concurrency

- [ ] No `async`/`await`, actors, `AsyncStream`, or new Combine usage
- [ ] Results read with `extractNoCancellableResultData()`, not `result` + unwrap
- [ ] Straight chains via `insertingHead`/`insertingTail`; fan-in via
      `CompoundOperationWrapper(targetOperation:dependencies:)`; a wrapper built from an earlier
      result via `OperationCombiningService.compoundNonOptionalWrapper`
- [ ] `[weak self]` in every `execute`/`executeCancellable` completion and subscription callback
- [ ] Lock is `private let mutex = NSLock()`; no callbacks or calls into other objects while it is
      held
- [ ] `CancellableCallStore` used for anything the user can re-trigger; cancelled on teardown
- [ ] No `waitUntilFinished: true` on the main thread in app code
- [ ] Queue taken from `OperationManagerFacade` and injected, not created inline
- [ ] Debounce (`Debouncer`) on rapidly changing inputs feeding network calls

**Ref:** code/concurrency.md

## Subscriptions & Providers

- [ ] Providers stored in a property (not discarded)
- [ ] Cleared via `AnyProviderAutoCleaning` before re-subscribing
- [ ] `.failure` branches handled, not ignored
- [ ] Remote subscription ids detached
- [ ] `EventCenter` observers removed on teardown
- [ ] Process-wide state acquired in a lifecycle hook (e.g. `DeviceOrientationManager.enableLandscape()`
      in `viewWillAppear`) is released on **every** teardown route — including routes added later that
      bypass the screen's own close action

**Ref:** architecture/data-flow.md

## UI

- [ ] Layout only in `ViewLayout`; ViewController binds and forwards
- [ ] Subviews built with `.create { }`; SnapKit for constraints
- [ ] Colors via `R.color.*`, fonts via `UIFont` style extensions, images via `R.image.*`
- [ ] Composite styles via `apply(style:)` / `applyDefaultStyle()` rather than ad-hoc property sets
- [ ] No light-mode branches or `traitCollection` appearance checks
- [ ] No magic numbers — `UIConstants` for screen-standard metrics, a `Constants` enum in an
      extension for the rest
- [ ] Existing components from `Common/View`, `Common/ViewController`, `UIKit_iOS` reused
- [ ] Cells bind view models; no formatting or image loading logic inline
- [ ] Images loaded through `ImageViewModelProtocol` (cancellable)
- [ ] `required init?(coder:)` marked `@available(*, unavailable)`

**Ref:** code/ui-uikit.md

## Localization

- [ ] No hardcoded user-visible strings
- [ ] Every string uses `R.string(preferredLanguages: locale.rLanguages).localizable.*`
- [ ] `applyLocalization()` implemented and re-runs `setupLocalization()`
- [ ] View-model factories take `locale: Locale` and return plain values; the Presenter is
      `Localizable` and re-provides the view from `applyLocalization()`
- [ ] Amounts/prices/dates via formatter factories, not interpolation
- [ ] Existing `common.*`/feature keys reused; new keys dotted lowercase, added to `en.lproj` only
      (and the extension catalog when push-facing)

**Ref:** code/localization.md

## Naming & Hygiene

- [ ] VIPER suffixes exact; factories, facades, services and VIPER protocols end with `Protocol`;
      a small role protocol is named `-ing` (`SwapLastPairStoring`); traits read as adjectives
- [ ] Descriptive names, no abbreviations, domain typealiases over raw `String`/`Data`
- [ ] Interactor→Presenter callbacks named `didReceive(...)`
- [ ] New classes are `final` unless built for subclassing
- [ ] Private methods in a `private extension` under `// MARK: Private`
- [ ] Large types split into `Type+Concern.swift` extension files
- [ ] No comments by default (`///` included); a kept one stops a wrong "fix" and is true for every
      case; no ADR, ticket or other-repository references; no commented-out code
- [ ] Bug fixed with the smallest diff in the code's existing shape; no speculative generality
- [ ] Existing helpers, views and strings reused; a second copy extracted into a shared helper
- [ ] Dead code, unused imports, and debug leftovers removed
- [ ] No `print`/`NSLog`; logger injected, not `Logger.shared` in a method body
- [ ] No secrets, mnemonics, or keys in logs or error text
- [ ] Nesting ≤ 3; functions ≤ ~50 lines; ≤ ~5 parameters
- [ ] Type bodies under 400 lines (SwiftLint warning threshold)
- [ ] `swiftlint:disable` avoided, or scoped with `:next` and justified

**Ref:** code/naming-and-hygiene.md

## Dependency Injection

- [ ] Dependencies injected through `init` from the `ViewFactory`
- [ ] Protocols, not concrete types
- [ ] Non-optional when always present
- [ ] No `.shared` singleton access inside Presenter/Interactor/service method bodies
- [ ] Analytics tracked through the `AnalyticsTracking` mix-in; no tracker injected

**Ref:** architecture/services-lifecycle.md, code/naming-and-hygiene.md

## Persistence

- [ ] Repository + mapper; no direct CoreData access
- [ ] Mapper `transform` throws on corrupt data
- [ ] `BigUInt` stored as `String` per convention
- [ ] Predicates in `NSPredicate` extensions, not inline
- [ ] `SettingsManager` instead of `UserDefaults`
- [ ] Schema change accompanied by a model version + migration and the
      `*StorageParams.modelVersion` switch

**Ref:** code/data-persistence.md, code/migrations.md

## Chain & Networking

- [ ] Connection/runtime from `ChainRegistry` through the throwing `…OrError` accessors
- [ ] Storage paths and calls from declared types, not string tuples
- [ ] Decoding uses the chain's coder factory
- [ ] Typed HTTP constants (`HttpMethod`, `HttpContentType`, `HttpHeaderKey`)
- [ ] `Decodable` DTOs parsed at the boundary; no `[String: Any]` passed deeper
- [ ] URLs from config; no reachability pre-checks; no custom retry over the connection layer

**Ref:** code/networking.md, architecture/chain-registry.md

## Tests

- [ ] Test file mirrors the source path
- [ ] Existing generators/stubs reused (`ChainModelGenerator`, `AccountGenerator`, `*Stub`)
- [ ] Cuckoo mocks regenerated; `Cuckoofile.toml` updated for new mocked protocols
- [ ] No `sleep()`; `XCTestExpectation` + `wait(for:timeout:)`
- [ ] In-memory storage facades, never the real store
- [ ] Behaviour change updates the tests that already cover it
- [ ] New tests target pure logic, operation factories, mappers, maths, migrations or parsing;
      no new presenter suite, Cuckoo view/wireframe mocks, hand-written spy or UI-frame assertions
- [ ] No test for a single analytics event (catalog case or Presenter emission); analytics tests
      change only with the shared mechanism (buckets, content values, envelope, consent, upload)
- [ ] A few core tests per feature, sized like the sibling feature's suite
- [ ] Behaviour-sentence test names, `final` test class, helpers in a `private extension`; no
      `// given`/`// when`/`// then` comments or assertion messages
- [ ] Wrappers run on a fresh `OperationQueue` with `waitUntilFinished: true`, results read with
      `extractNoCancellableResultData()`
- [ ] No production API, `init` parameter or widened visibility that only tests use

**Ref:** code/testing.md

## PR Hygiene

- [ ] No unrelated changes in the diff
- [ ] Peer files updated (`Protocols.swift`, mocks, tests)
- [ ] `Package.resolved` included with any dependency bump
- [ ] Generated files not hand-edited
- [ ] Style consistent with surrounding code

## Comment Style

```
**[severity]** `file:line`

Description of the issue.

**Fix:** Concrete suggestion or code example.

*Ref: checklist-section*
```

## Verdict Format

```
## Code Review

**Verdict:** X blocking / Y major / Z minor

### Blocking
- [file:line] Description. Fix: ...

### Major
- [file:line] Description. Fix: ...

### Minor
- [file:line] Description. Suggestion: ...
```
