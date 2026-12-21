# Mobile analytics

## Shared event contract

For Nova team changes, check the contract **before** adding, renaming, moving or removing an event, changing its fields or timing, or reviewing a user flow. This includes analytics changes hidden inside feature work.

1. Read the current `analytics/README.md`, `events.md`, `properties.md` and relevant `alignment.md` entries in the private `novasamatech/nova-team-hub` repository. Use a refreshed clone (`$NOVA_TEAM_HUB`, sibling or home directory) or GitHub. Compare the tracking plan with the local call sites and the other client’s current implementation. Search by action, screen, outcome and synonyms as well as literal names.
2. **Inspect open PRs, including drafts, only in the Hub and the other client’s repository.** From Android check `novasamatech/nova-wallet-ios` alongside the Hub. From iOS check `novasamatech/nova-wallet-android` alongside the Hub. Enumerate all pages, inspect relevant changed files and diffs, and follow stacked branches. Titles alone miss embedded changes. Check base, current head, review and merge status. Repeat before handoff and reconcile changes since the first check. If the catalogue is still proposed, read its PR head.
3. Reuse the same wire name, keys, types, values, units, omissions, trigger and frequency. Prefer an additive property for a new dimension. When only spelling differs and the contract is silent, adapt this client to the established peer event. Keep local code names idiomatic. For real differences, weigh the spec, privacy, trigger accuracy and continuity of existing reports. Choose and document the better contract. Preserve deployed meanings and flag only unresolved product decisions or breaking migrations.
4. For missing or changed contracts, reuse a matching Hub PR or open one on a dedicated branch against the Hub default branch before introducing new tracking. Include the trigger, exclusions, typed properties, optional values, platform coverage, call sites and examples. Document existing peer events too. Reuse a compatible pending proposal provisionally and check its final form before merging. Never silently fork a name or overwrite another author's work.
5. Link any Hub proposal in the task chat and invite review. Whenever you notice a relevant open PR from the other platform, share its link and suggest reviewing it, even if you opened no PR and the catalogue needs no edits. Ask for it to be merged into its target branch once ready. Flag drafts, conflicts and stacked dependencies first. Do not merge or contact others automatically. Keep private Hub material out of public PRs.

Read-only tasks report findings only. Respect explicit scope and publication permissions. If access is missing, report what could not be verified and continue independent work without inventing a contract. A coverage gap calls for investigation, not an automatic event for every control.

## iOS implementation and review

- Compare `Packages/NovaAnalytics/Sources/NovaAnalytics/Model/AnalyticsEventName.swift`, `AnalyticsPropertyKey.swift`, `Events/` and the consuming presenters or services with Android's `AnalyticsEvent.kt`, `BittensorAnalyticsEvent.kt` and feature helpers.
- Use the typed NovaAnalytics model and existing `AnalyticsTracking` helpers. Preserve consent gating, content validation and value bucketing. Never send wallet identifiers, exact user amounts, untrusted text, raw errors or URLs.
- Trace the actual trigger and a case where it must stay silent. For example, entering a tab is a visit and rebinding its visible presenter is not. Verify omission of unknown optional fields and preservation of false values. Use the existing [test guidance](testing.md) and [NovaAnalytics scheme](build-and-tooling.md) when applicable.
- Report analytics separately for user-facing work. Include coverage, intentional omissions, unresolved differences and checks actually run.
