# Analytics — Seams, Companions, Funnels

How a screen sends analytics events. New screens, and legacy screens you migrate, use the seam
pattern below. Most screens still use the legacy pattern (see Status); do not copy it.

## The Rule

Presenter, interactor and validation files carry **no analytics**: no tracking calls, no
analytics-only state, no analytics parameters, no `import NovaAnalytics`. All of a screen's
analytics lives in one companion, `<Module>Analytics.swift`, in the module folder. The companion
watches the calls that cross the VIPER boundaries from outside, so feature code reports nothing.

## How the Pieces Fit

| Piece | Where | Role |
|---|---|---|
| `NovaAnalytics` | `Packages/NovaAnalytics` | `AnalyticsEvent` constructors, consent, queue, upload. Event names, keys and values are a wire contract shared with Android |
| `AnalyticsTracking` | `Common/Services/Analytics/AnalyticsTracking.swift` | Mixin; `trackAnalytics(_:)` sends through `AnalyticsFacadeFactory.createDefault()` (a no-op facade under unit tests) |
| `@ModuleSeam` | `Packages/NovaModuleSeam` | Macro on a protocol; generates a `<P>Seam` that notifies an observer around every forwarded call |
| Companion | `<Module>Analytics.swift` in the module | Observes the seams, owns all analytics state, sends the events |
| `ModuleSeamScope` | `Packages/NovaModuleSeam` | One per screen; keeps the member seams alive, names the companion, is bound as a task-local during every seam call |
| `FunnelTracker<Family>` | `Common/Services/Analytics/FunnelTracker.swift` | initiated / confirmed / completed / failed, plus abandoned on release |
| Validation reporting | `Common/Validation/` | `DataValidationRunner` reports stops, resumes and its release to the companion |
| Retry reporting | `Common/Protocols/RetryAlertReporting.swift` | Shared retry alerts report presentation and tap to the companion |

```
View ─▶ [PresenterSeam] ─▶ Presenter ─▶ [InteractorInputSeam] ─▶ Interactor
                             │  ▲        (only where needed)         │
                             │  └──── [InteractorOutputSeam] ◀───────┘
                             ├──▶ [ViewSeam] ─▶ View              (only where needed)
                             └──▶ [WireframeSeam] ─▶ Wireframe    (only where needed)
each seam: observe(call, .will) → forward with the scope bound → observe(call, .did)
Companion ─▶ FunnelTracker / trackAnalytics ─▶ NovaAnalytics
    ▲ DataValidationRunner and RetryAlertReporting report through ModuleSeamScope.current
```

## `@ModuleSeam`

For a protocol `P` (the full name, e.g. `StartStakingConfirmInteractorOutputProtocol`) it generates:

| Generated | Content |
|---|---|
| `enum PCall` | One case per method, named after the base name. Methods sharing a base name append the first label distinct at its position in UpperCamel: `didReceive(price:)` → `.didReceivePrice`; a shared prefix like `presentUpToForFee(from:available:fee:…)` uses `maxClosure` or `getToken`. The first label must be named (`didReceive(_:)` overloads fail with "cannot name the call case"). Associated values are the parameter types without `@escaping`, `@autoclosure`, `@Sendable`. Properties get no case |
| `protocol PObserver: AnyObject` | `func observe(_ call: PCall, phase: ModuleSeamPhase)` |
| `protocol PForwarding` | Refines `ModuleSeamForwarding`, each parent's `Forwarding`, each `refining:` protocol and its `Forwarding` |
| `final class PSeam: ModuleSeamBase, P, PForwarding` | `init(_ target: any P & AnyObject, scope: ModuleSeamScope, role: ModuleSeamRole)` |
| `extension P where Self: PForwarding` | The forwarding body of every requirement |

A forwarded method notifies `.will`, forwards inside `ModuleSeamScope.withCurrent(seamScope)`,
notifies `.did`, then returns. Properties forward get/set and notify nothing. Only calls that cross
the seam are observed; a target's default implementation calling another requirement on `self` is
not seen.

**Phases.** `.will` puts intent before its effect: SubtensorConfirm sees `confirm` before the view
update it causes, which its price-move pairing relies on. `.did` lets the companion read presenter
state the call just changed (StakeSetup's resolved target after `didReceiveQuickPickSnapshot`).
Seam calls made during the forwarded call are observed in between. Pick, per event, the phase that
reproduces today's order; the capture diff checks it.

**Inherited parents.** `PForwarding` inherits `<Parent>Forwarding` for every protocol in `P`'s
inheritance clause except `AnyObject`, so every parent must be annotated too, transitively; an
unannotated parent fails to compile. A call is reported under the protocol that declares it:
`SubtensorStakeSetupInteractorOutputProtocolSeam` reports `didReceiveBaseError` as a
`SubtensorBaseInteractorOutputProtocolCall`, so the companion also conforms to
`SubtensorBaseInteractorOutputProtocolObserver`. A missing observer conformance loses events
silently. Two annotated parents declaring the same requirement make the child ambiguous; move the
requirement into one shared annotated parent (as `SubtensorSharedStateHolding` does).

**`refining:`.** Shared protocols often implement requirements in constrained extensions
(`extension SubtensorErrorPresentable where Self: AlertPresentable & CommonRetryable`). A seam meets
those constraints and `PForwarding`, so Swift finds two equally specific candidates ("multiple
matching functions"). `refining:` makes `PForwarding` refine the listed protocols, so the forwarding
extension wins. The list is the **union of the constraints of every constrained default extension**
of `P` — `@ModuleSeam(refining: AlertPresentable.self, CommonRetryable.self, ErrorPresentable.self)`
on `SubtensorErrorPresentable` — and every listed protocol must itself be annotated. Unconstrained
defaults need nothing. A new constrained extension that is not added to the list breaks every seam
of that protocol, in a file far from the change.

**Diagnostics.** `@ModuleSeam cannot wrap '<name>': <kind> requirements are not supported` for
generic methods (including `some` parameters), `async`, `throws`, `static`/`class`, variadic,
`inout`, subscripts, associated types and initializers; also `can only be attached to a protocol`
and `cannot name the call case for '<name>'`. **Known limits** (none blocks a protocol today): a
zero-argument overload next to a labelled one (`reload()` + `reload(animated:)`), or an overload
with a `_` first label, cannot be named;
attributes and modifiers (`@discardableResult`, `@MainActor`, `nonisolated`) are dropped from the
generated bodies; `Swift.Void` / `Swift.Optional<T>` are not recognised, so write `Void` and `T?`.

## Lifetime

| `ModuleSeamRole` | Holds target | Holds scope | Kept alive by the scope | Used for |
|---|---|---|---|---|
| `.anchor` | strongly | strongly | no | the presenter seam the view controller holds |
| `.member` | strongly | weakly | yes | interactor input/output, wireframe |
| `.weakMember` | weakly | weakly | yes | the view |

```
ViewController ─▶ PresenterSeam (.anchor) ─▶ Presenter
                        └─▶ ModuleSeamScope ─▶ member seams ─▶ interactor / wireframe / presenter
                                            └─▶ view seam ┄┄▶ ViewController (weak)
every seam ─▶ companion (seamObserver)        companion ┄┄▶ presenter (weak var source)
```

The scope holds the companion weakly and every seam holds it strongly, so the companion lives as
long as the seams: its `deinit` marks the moment the screen goes away.

- **A view seam never outlives its view controller.** Keep it in the presenter's `weak var view`,
  never in a strong property or an escaping closure: `controller`, `isSetup` and other non-optional
  results forward through `seamRequiredTarget`, which preconditions on a released target. Stored
  closures in shared presentables capture `view` weakly (`AddressOptionsPresentable`,
  `GetTokenOptionsPresentable`, `RampFlowManaging`); keep new ones the same.
- **The task-local is weak.** A `Task {}` started inside a seam call does not keep the screen alive;
  it reads `ModuleSeamScope.current == nil` once the scope is gone.
- **Create the companion, its trackers and the scope inside the ViewFactory call.** `FunnelTracker`
  captures its sink at creation; create it in the companion's `init`, not lazily at `.setup`.
- **No presenter reads in `deinit`.** `source` may be gone. Snapshot what the abandon event needs
  while handling signals (StakeSetup `snapshotAbandon()` after each `.did`).
- **`.released` may arrive off the main thread**; state it touches needs a lock
  (`SubtensorValidationOutcomes` uses `NSLock`).

## Companion Rules

A `final class` conforming to the `PObserver`s it needs, to `AnalyticsTracking` when it sends events
directly (`StartStakingConfirmAnalytics` only owns a funnel), and to `DataValidationObserving` /
`RetryAlertObserving` when the screen reports those. The ViewFactory
creates it with immutable inputs (model, chain asset, wallet type). It builds events from exactly
three kinds of signal:

1. **Seam calls**, either phase, with their arguments (`showConfirmation(_, model)` on the StakeSetup
   wireframe seam).
2. **Reports from shared infrastructure** through the scope captured inside a seam call (validation
   runners and validators, retry alerts).
3. **Read-only presenter state** through a narrow source protocol, read while handling 1 or 2.

Anything else is a reason to stop and ask the owner, not to invent a workaround.

- **Presenter-computed values come through the source protocol**, declared in the companion file
  (`SubtensorConfirmAnalyticsSource`) together with the presenter's conformance. The ViewFactory sets
  `analytics.source = presenter`; the presenter never references the companion. State only analytics
  reads lives in the companion (ClaimRewards derives `isPriceResolved` from `didReceivePrice`).
- **Unmigrated child modules** get their analytics values built in the wireframe from domain values:
  `SubtensorStakeSetupWireframe.validatorSelectAnalytics(recommendedHotkey:)`; the presenter passes
  only `recommendedHotkey`.
- **Derive, don't thread**: analytics values come from domain extensions
  (`SubtensorOperationOrigin.analyticsFlow`), not from factory parameters.
- Prefer a `switch` that names the ignored calls over `default:`, so a new requirement forces a
  decision.

## Validation Analytics

- **Identity.** `DataValidationId` (`Common/Validation/DataValidationObserving.swift`) is
  domain-neutral. Set it with `.identified(as:)` where the validator is built: in the factory
  (`BaseDataValidatingFactoryProtocol`, `SubtensorValidationFactory`), or at construction for an
  inline validator (ClaimRewards `.claimNotPending`). Validation code holds no analytics types.
- **Capture.** `DataValidationRunner.init` captures `DataValidationScope.currentObserver` weakly: the
  scope's companion, if it is `DataValidationObserving`. A runner built outside a seam call reports
  nothing. It reports `.stopped(id, problem)`, `.resumed` and `.released` (from `deinit`) with
  `ObjectIdentifier(runner)`; `SubtensorValidationFactory.passesRealtimeQuote` adds `.asyncOutcome`.
- **Per-runner state** lives in `SubtensorValidationOutcomes`: a warning becomes pending; the same
  warning again on that runner while it is pending is ignored; another warning cancels it; a
  resume sends `proceeded`; `.error` sends `blocked`; release cancels what is pending.
- **Allowlist.** Ids are attached in shared factories, so each companion passes its own
  `reportedValidations` to `SubtensorValidationOutcomes.isReported(_:allowlist:)`. `.fee` and
  `.balance` fire on every `BaseDataValidatingFactoryProtocol` flow; `.balance` covers four checks.
- **Never wrap validators.** Async outcomes are keyed by the delegate's identity, which must be the
  runner; `identified(as:)` passes the delegate through.

## Retries

- `RetryAlertReporting.reporting(_:)` wraps the retry action of `FeeRetryable.presentFeeStatus`,
  `CommonRetryable.presentRequestStatus(on:with:)` and `presentTryAgainOperation`. With a scope
  current (they run inside a seam call), it calls `didPresentRetryAlert` and, on tap, `didTapRetry`
  on a `RetryAlertObserving` companion. Other retry alerts (`MultiExtrinsicRetryable`, a hand-built
  `AlertPresentableViewModel`) are not reported.
- **The retry action runs inside the screen's scope** (held weakly), so re-run validation reports.
- **Pairing** (`SubtensorDataRetryPairing`): `beginFailureHandling(_:)` in the `.will` phase and
  `endFailureHandling()` in the `.did` phase of the **same** output call; an alert presented in
  between belongs to that failure. A tap with no bound failure sends nothing.
- **View-action retries** come from the presenter seam plus source state (StakeSetup `.retry` with
  `presetError`).

## Funnels

`AnalyticsFunnelFamily` (`Subject`, `Stage`, static `initiated`/`confirmed`/`completed`/`failed`/
`abandoned`, each `nil` by default) wraps existing `AnalyticsEvent` constructors, so nothing changes
on the wire. Families: `StakeFunnel` (`Modules/Staking/Model/`), `SubtensorStakeFunnel`
(`Modules/Staking/Subtensor/Analytics/`). `FunnelTracker` sends on `record(_:)` and sends
`abandoned` from `deinit` unless proceeded. `proceedsOn:` keeps the screen's existing proceed point:
StartStakingConfirm `.completed`; SubtensorConfirm `.confirmed`, plus `markProceeded()` on the
watch-only block; SubtensorStakeSetup `.initiated`. New families stay in the app target.

## Recipes

**Add analytics to a new screen**
1. Annotate the protocols whose calls you need: usually presenter and interactor output; view and
   wireframe only when an event needs them. Add parents and `refining:` as above
   (`grep -rn "@ModuleSeam" novawallet` shows what is annotated).
2. Write the companion: immutable inputs, funnel if any, observer conformances, source protocol.
3. Wire the ViewFactory as `SubtensorConfirmViewFactory` does: companion → scope → member seams →
   presenter → view controller with the presenter seam as `.anchor` → view seam `.weakMember` and
   output seam `.member` → `presenter.view`, `interactor.presenter` (`interactor.basePresenter` on
   the Subtensor screens), `analytics.source`. A validation factory whose alerts the companion needs
   gets the wireframe seam as `presentable` and the real view controller as `view`.
4. Write capture scenarios (kit README, "Writing scenarios"), run them, check the stream holds
   exactly the expected events, then `revert.sh`.

**Migrate a legacy screen**
1. List today's analytics: `+Analytics.swift`, inline `track*` calls, `AnalyticsAbandonTracker` and
   `markProceeded()`, analytics parameters, analytics-only presenter state.
2. Write the capture scenarios as two assemblies with identical test names, step labels and
   driving code: a **legacy assembly** (presenter entry = the presenter, no companion) and a **seam
   assembly** mirroring the new ViewFactory. The seam types do not exist at the pre-change commit,
   so one file cannot serve both (details in the kit README). Record the baseline there with the
   legacy assembly: success, failure, leave, each validation stop, every retry that re-runs work.
3. Map each event to a signal kind and phase. If one does not fit, stop and ask.
4. Annotate, write the companion, wire the ViewFactory.
5. Delete the analytics from presenter, interactor and validation files, and the `+Analytics.swift`;
   `grep -nE "import NovaAnalytics|trackAnalytics|AnalyticsEvent|AnalyticsAbandonTracker|track[A-Z]"`
   over those files returns nothing.
6. Build and run the unit tests.
7. Run the kit after the change with the seam assembly: `diff.sh` against the baseline says
   `IDENTICAL`, and the kit's leak probe reports no surviving presenter or companion. Then
   `revert.sh`, and commit only your own paths.
8. Manual extra: Xcode's memory graph on a simulator or device after dismissal shows no
   `FunnelTracker`, `ModuleSeamScope` or `*Seam` left.

**Add or change an event**
1. Add a public static constructor in `Packages/NovaAnalytics/Sources/NovaAnalytics/Model/Events/`
   (`AnalyticsEvent.init` is internal), the name in `AnalyticsEventName` (raw values are the wire
   contract; never rename) and keys in `AnalyticsPropertyKey`.
2. Mirror Android: same name, properties and values. Raise a mismatch for a joint decision.
3. Send it from the companion, or add it to the funnel family.

## Verification and Tests

- **Capture kit**: [.claude/harness/analytics-capture/README.md](../../harness/analytics-capture/README.md)
  (scripts `bin/apply.sh`, `bin/run.sh`, `bin/diff.sh`, `bin/revert.sh`). It prints every event
  and analytics-carrying child navigation per scenario step, and probes for a leaked presenter or
  companion. Cycle: `apply.sh` → `run.sh` for a baseline on the pre-change commit → `run.sh` after
  the change → `diff.sh` → `revert.sh` (a migration applies a legacy assembly for the baseline and a
  seam assembly after). A refactor or migration must give `IDENTICAL`; an intended analytics change
  shows only the lines you meant to change. Use it for any change that can move an event. Its
  output is evidence, not a committed test.
- **Warning**: while applied, the kit edits `AnalyticsFacadeFactory.swift` (a `captureFacade` hook)
  and `novawallet.xcodeproj/project.pbxproj`, and adds `novawalletTests/AnalyticsCapture/`. Always
  run `bin/revert.sh` before committing anything.
- **Test budget**: at most 10% of the feature's added production lines, and only for the macro and
  seam runtime, funnels, runner reporting and shared helpers. No presenter, interactor, view
  controller, companion or flow tests.
- **Package tests** run with `swift test` on the macOS host and are not in CI; see
  `Packages/NovaModuleSeam/README.md`.

## Status

Migrated: StartStakingConfirm, SubtensorConfirm, SubtensorStakeSetup, SubtensorUnstakeSetup,
SubtensorClaimRewards. Everything else is legacy:

```bash
find novawallet -name '*Presenter+Analytics.swift'
grep -rl AnalyticsAbandonTracker novawallet --include='*Presenter*.swift'
grep -rl 'trackAnalytics(' novawallet --include='*Presenter*.swift'
```

Six unmigrated Subtensor presenters still use `dataAnalytics` (`SubtensorDataAnalytics`). No lint
rule enforces the rule yet. The macro builds swift-syntax from source: about +30 s (+13.5%) on a
clean Debug build; incremental builds are unaffected.

## Known Latent Properties

None is reachable today; recheck them when you widen the pattern.
- **Seams hold the companion strongly** (`seamObserver`). A closure or alert that keeps a member
  seam alive keeps the companion alive too, which delays its abandon event.
- **`MessageSheetPresentable` keys its sheet holder on the `view` argument** (an associated
  object), so a view seam in one call and the view controller in another do not match.
- **Child modules built inside a seam call inherit the parent scope.** A runner or retry alert
  created during the child's construction would report to the parent's companion.

## Hard Rules

1. No analytics in presenter, interactor or validation files; one companion per screen.
2. Only the three signal kinds; otherwise stop and ask.
3. Annotate every parent; `refining:` lists every constraint of every constrained default.
4. View seams are `.weakMember`, held and captured weakly; `deinit` never reads the presenter.
5. Validator ids are set where validators are built; companions filter by allowlist; no wrappers.
6. Every change that can move an event is checked with the capture kit: `IDENTICAL` for refactors
   and migrations, only intended lines otherwise; the kit is reverted before any commit.

## Related

- architecture/viper.md — module assembly; code/error-handling.md — validation runners and retries
- `Packages/NovaModuleSeam/README.md`, `Packages/NovaAnalytics/README.md`
