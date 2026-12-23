# Screen analytics

For new and migrated screens, put tracking and analytics-only state in one
`<Module>Analytics.swift` companion. Keep presenters, interactors and validators free of
tracking calls, analytics parameters and `import NovaAnalytics`. Older presenter extensions
are migration sources. Use [StartStakingConfirm](../../../novawallet/Modules/Staking/StartStakingConfirm/)
for a simple funnel and [SubtensorConfirm](../../../novawallet/Modules/Staking/Subtensor/SubtensorConfirm/)
for validation, retries and presenter state.

## Wire the screen

1. Apply `@ModuleSeam` to the VIPER protocols you need to observe and their parents except
   `AnyObject`. Use `refining:` for constrained defaults. See the
   [macro guide](../../../Packages/NovaModuleSeam/README.md) for supported requirements.
2. In the ViewFactory, create the companion with immutable inputs, then
   `ModuleSeamScope(observer: analytics)`. Create funnel trackers in the companion’s initializer.
3. Give the view controller the presenter seam as `.anchor`. Use `.member` for interactor
   and wireframe seams. If observing the view, use `.weakMember` and keep `presenter.view`
   weak. Capture the view weakly in stored closures. Give validation factories the real
   view controller and the wireframe seam when observing alerts.
4. Implement the observer of the protocol that declares each method, including inherited
   methods. Only calls crossing the seam are observed. Use `.will` for intent before
   forwarding and `.did` to read updated state. Name ignored cases in switches.

## Choose a trigger

Use call arguments, scoped validation or retry reports, and read-only presenter state
while handling those signals. If none fits, ask the owner before adding a new mechanism.

- **State** — Declare a narrow source protocol and the presenter’s conformance in the
  companion file. Assign `analytics.source = presenter` weakly. Derive values for legacy
  child modules in the wireframe from domain inputs.
- **Events** — Use typed constructors in [NovaAnalytics](../../../Packages/NovaAnalytics/Sources/NovaAnalytics/Model/Events/)
  through `AnalyticsTracking` or a funnel. Preserve wire names, keys, values and timing
  across clients. Check Android parity and flag differences.
- **Funnels** — Preserve the original proceed point with `FunnelTracker(proceedsOn:)`.
  Snapshot abandonment data before release. Never read the presenter in `deinit`.
  Retaining a seam also retains its companion and can delay abandonment.
- **Validation** — Set `.identified(as:)` where validators are built. Preserve the runner
  as delegate. Create it inside the seam call so it captures the observer. Filter IDs per
  screen and protect state touched by `.released`, which can arrive off the main thread.
- **Retries** — Pair `beginFailureHandling` in `.will` with `endFailureHandling` in `.did`
  of the same output call. Track a retry tap only for an alert bound to that failure.

## Migrate and verify

Use the [capture kit](../../harness/analytics-capture/README.md) to compare event streams
when migrating a screen or changing a trigger. Revert its temporary hooks before committing.

Record the current events and child navigation before removing inline tracking,
`+Analytics.swift` extensions and abandon trackers. Compare success, failure, dismissal,
validation stops and retries. Check event order, payloads, duplicate suppression and
release of the presenter and companion. A migration must preserve the baseline. Explain
any intended behavior changes separately.

Build the app and run the [relevant tests](testing.md). After macro changes, run the
[package tests](../../../Packages/NovaModuleSeam/README.md#testing) on macOS.
