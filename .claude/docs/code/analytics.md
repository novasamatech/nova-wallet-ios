# Screen analytics

For new and migrated screens, put tracking and analytics-only state in one
`<Module>Analytics.swift` companion. Keep presenters, interactors and validators free of
tracking calls, analytics parameters and `import NovaAnalytics`. Older presenter extensions
are migration sources. Use [StartStakingConfirm](../../../novawallet/Modules/Staking/StartStakingConfirm/)
for a simple funnel and [SubtensorConfirm](../../../novawallet/Modules/Staking/Subtensor/SubtensorConfirm/)
for validation, retries and presenter state.

## Shared event contract

For user-facing changes and reviews, trace screens, actions and outcomes, including moved
flows. Check the contract before adding, changing or removing tracking. Investigate gaps
before proposing an event.

1. In the private `novasamatech/nova-team-hub`, read `analytics/README.md`, `events.md`,
   `properties.md` and relevant `alignment.md` entries via GitHub or a refreshed clone
   (`$NOVA_TEAM_HUB`). Search by intent and synonyms. Compare the plan, `AnalyticsEventName`,
   `AnalyticsPropertyKey`, event constructors and actual triggers in companions, funnels,
   services or legacy code with Android’s `AnalyticsEvent.kt`, `BittensorAnalyticsEvent.kt`
   and feature helpers.
2. Before choosing an event and again before handoff, check all pages of open PRs,
   including drafts, **only in the Hub and `novasamatech/nova-wallet-android`**. Inspect
   relevant files and diffs, follow stacked branches and check base, head, review and
   merge status. Read pending catalogue changes at the PR head and reconcile updates.
3. Reuse wire names, keys, types, values, units, omissions, triggers and frequency.
   Prefer an additive property for a new dimension. If only spelling differs and the
   catalogue is silent, follow Android’s established spelling. Preserve deployed meanings.
   Document the rationale for differences and flag breaking changes or open decisions.
4. For missing or changed contracts, reuse a Hub proposal or, when authorized, open one
   from a dedicated branch against its default branch before adding tracking. Include
   triggers, exclusions, typed and optional fields, platform coverage, call sites and
   examples, including existing Android events. Recheck pending proposals before merging.
5. In the task chat, link Hub proposals and relevant Android PRs, even when no catalogue
   edit is needed. Invite review and suggest merging when ready. Flag drafts, conflicts
   and dependencies. Never merge or contact others automatically.

Read-only tasks report findings only. Respect publication permissions, keep private Hub
content out of public PRs and report missing access. Continue independent checks without
guessing a contract.

## Wire the screen

1. Apply `@ModuleSeam` to the VIPER protocols you need to observe and their parents except
   `AnyObject`. For each seam you instantiate, add `extension PSeam: PForwarding {}` next
   to protocol `P` so whole-module optimization sees the conformance. Use `refining:` for
   constrained defaults. See the [macro guide](../../../Packages/NovaModuleSeam/README.md)
   for supported requirements.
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
  through `AnalyticsTracking` or a funnel. Preserve consent checks, content validation and
  value bucketing. Never send wallet identifiers, exact user amounts, untrusted text,
  raw errors or URLs.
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

Trace a case that must fire and one that must stay silent, such as a tab visit and a
rebind of its visible presenter. Omit unknown optional fields and preserve meaningful
`false` and zero values. Report analytics separately for user-facing work, including
coverage, intentional omissions, unresolved differences and checks run.

Build the app and run the [relevant tests](testing.md), including the
[NovaAnalytics scheme](build-and-tooling.md#local-package-suites) for event model changes.
After macro changes, run the
[package tests](../../../Packages/NovaModuleSeam/README.md#testing) on macOS.
