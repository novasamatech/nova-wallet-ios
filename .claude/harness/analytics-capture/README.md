# Analytics capture kit

Use it for any change to analytics on a seam-wired screen, and for every migration of a legacy
screen to seams. It prints, step by step, every analytics event a screen sends and every child
navigation that carries analytics values, and it checks that the presenter and its analytics
companion are released. You record that stream on the commit before your change and again after
it, then diff the two.

**The kit is never committed into a build target or a test target.** Apply it to a worktree, run
it, revert it. Only the kit itself lives in git, here in `.claude/harness/analytics-capture/`;
presenter, interactor and flow tests stay banned from the targets.

## Layout

| Path | What it is |
|---|---|
| `core/AnalyticsCaptureTestCase.swift` | Base class. Substitutes a capturing facade in `setUp` (`track` and `trackAndFlush` both become EVENT lines); `scenario`, `step`, `drainMainQueue`. |
| `core/AnalyticsCaptureModule.swift` | `CaptureModule` (holds one assembled module) and `CaptureLeakProbe`. |
| `core/AnalyticsCaptureRecorder.swift` | `CaptureRecorder` (EVENT and NAV buffer, `CaptureRecorder.nav`), `CaptureOutput`, `CaptureEventFormatter`, `CaptureDescribe`. |
| `core/AnalyticsCaptureDoubles.swift` | `CaptureAlerts`, `CaptureAlertPresenting` (alert-recording wireframes), `CaptureViewDouble`. |
| `examples/staking-seams-pilot/` | Worked example: 87 scenarios over StartStakingConfirm, SubtensorConfirm, SubtensorStakeSetup, SubtensorUnstakeSetup and SubtensorClaimRewards, their doubles and fixtures, and `expected.txt`, their capture. |
| `bin/apply.sh`, `bin/run.sh`, `bin/diff.sh`, `bin/revert.sh` | The four commands. `bin/common.sh` holds the defaults, `bin/kit.py` the pbxproj, hook and diff logic. |

Core types are named `Capture*`. Everything named `Harness*` belongs to the pilot example.

## How apply and revert work

The kit is loose files plus a scripted pbxproj insertion, not a patch. A patch carries context
lines, so it stops applying as soon as the test file or the project file around it changes; the
scripted insertion only needs the target, its group and the facade's two declarations to exist.

`apply.sh`:

1. copies `core/*.swift`, plus the pilot with `--examples`, plus the scenario files or folders you
   pass, into `novawalletTests/AnalyticsCapture/`;
2. registers each file in the `novawalletTests` target (file reference, build file, an
   `AnalyticsCapture` group, the Sources phase) with ids that all start with `CA97C0DE`, then runs
   `plutil -lint`;
3. adds a six-line hook to `AnalyticsFacadeFactory`: a `static var captureFacade` that
   `createDefault()` returns when set. Without it `createDefault()` returns the no-op facade under
   unit tests and nothing can be captured;
4. keeps pre-apply copies of both edited files in `novawalletTests/AnalyticsCapture/.capture-state/`
   and rolls everything back if a step fails.

It refuses to run on the main checkout (override: `CAPTURE_ALLOW_MAIN_CHECKOUT=1`), on a worktree
where the kit is already applied, and when two sources share a file name.

`revert.sh` deletes every line that carries a `CA97C0DE` id, removes the hook and the folder, and
says whether both files now equal their pre-apply copies. Edits you made to them while the kit was
applied are kept. Running it twice is safe.

While applied, `git status` shows the folder, the pbxproj and the facade. Never commit in that
state: revert first, then `git add` only your own paths.

## Commands

Set `KIT=<worktree>/.claude/harness/analytics-capture`. Every script takes the target worktree
with `-w`, so the kit you run need not exist in the commit you capture.

```bash
bash $KIT/bin/apply.sh -w <worktree> [--examples] [<scenario.swift | folder>]...
bash $KIT/bin/run.sh -w <worktree> -s <simulator-udid> [-d <derived-data>] [-c <TestClass>]... <out.txt>
bash $KIT/bin/diff.sh [--reference] <before.txt> <after.txt>
bash $KIT/bin/revert.sh -w <worktree>
```

- `run.sh` runs `build-for-testing`, then `test-without-building` with `-only-testing` for every
  applied `AnalyticsCaptureTestCase` subclass (or each `-c`), with `RUN_IN_CI=true` as environment
  and build setting and parallel testing off. It writes the capture to `<out.txt>`, the raw log to
  `<out>.log` and ends the log with `CAPTURE scenarios=… events=… nav=… leaks=…` and
  `EXITCODE:<n>`. Exit 65 with a non-empty capture means a scenario assertion or a leak failed;
  read the log.
- Defaults: the simulator is the first booted one (`CAPTURE_SIMULATOR`); DerivedData is
  `~/Library/Developer/Xcode/DerivedData/analytics-capture-<worktree name>` (`CAPTURE_DERIVED_DATA`),
  about 15 GB, so delete it when done. Other overrides are in `bin/common.sh`.
- `diff.sh` prints both captures' counts, then `IDENTICAL` (exit 0), or the changed scenarios and
  a unified diff (`DIFFERENT`, exit 1); `LEAK` lines in the after capture also exit 1. It first
  refuses (`REFUSED`, exit 2) a capture with no scenarios, and a capture whose run log
  (`<name>.log` next to it) is missing or does not end with `EXITCODE:0`, so two failed builds or
  two runs failing the same assertion can never pass as `IDENTICAL`. `--reference` lets a
  committed before capture such as `expected.txt` have no run log; a log next to it must still end
  with `EXITCODE:0`, and the scenario check always applies.

### Waiting for run.sh

A build takes minutes. Launch it detached and wait in the foreground; never end your turn while it
runs, never use `tail -F | grep`, and never edit files in the worktree during the build.

```bash
nohup bash $KIT/bin/run.sh -w "$WT" -s "$SIM" "$OUT/after-1.txt" > /dev/null 2>&1 &
export LOG="$OUT/after-1.log"
perl -e 'for(1..560){ last if system("grep -q ^EXITCODE: $ENV{LOG}")==0; sleep 1 }'
grep -q '^EXITCODE:0$' "$LOG" || { grep -E 'error:|failed -|EXITCODE:' "$LOG" | tail -20; }
```

Repeat the `perl` call until the grep hits (Workflow agents: at most 120 iterations per call),
then check the value: anything but `EXITCODE:0` is a failed build or a failed scenario, and its
capture is unusable (`diff.sh` refuses it). Fix the cause and rerun under a new name.
Use a new output name for every run. If you reuse one, a waiter that starts before `run.sh`
truncates the old log sees its stale `EXITCODE:`; wait on `pgrep -f "run.sh.*after-1"` until it is
empty instead. If the simulator says "Busy" or preflight fails, boot it
(`xcrun simctl boot <udid>`) and rerun.

## Recipe

1. **Write the scenarios** in a folder outside the repo (your scratchpad), see below. A change on
   a screen that is already seam-wired uses one set of files for both commits. **A migration
   cannot**: the assembly mirrors the ViewFactory object for object, and at the pre-change commit
   there is no companion, no seams and no `<Protocol>Seam` types, so the post-migration assembly
   does not compile there. A migration therefore needs three folders:
   - `shared/`: the test class, the tests, the drive helpers, the fixtures and every double whose
     protocol is the same on both commits;
   - `legacy/`: the assembly as the pre-change ViewFactory builds it (`presenterEntry` and
     `output` are the presenter itself, `companion: nil`), plus any double whose protocol the
     migration changes;
   - `seams/`: the assembly as the post-change ViewFactory builds it, with the same function
     names and signatures, plus the post-change variants of those doubles.
     `examples/staking-seams-pilot/SeamsPilotAssemblies.swift` and
     `SeamsPilotSubtensorAssemblies.swift` are that post-change shape.

   Test names, step labels and driving code are identical on both sides; only the assemblies
   (and changed doubles) differ. Give each variant the same file name in both folders, so that
   applying both by mistake fails `apply.sh`'s duplicate-name check.
2. **Baseline on the pre-change commit**, in a temporary detached worktree, never in the main
   checkout:
   ```bash
   git worktree add --detach "$BASE" <pre-change-sha>
   cp <main checkout>/novawallet/env-vars.sh <main checkout>/novawallet/GoogleService-Info-*.plist "$BASE/novawallet/"
   bash $KIT/bin/apply.sh -w "$BASE" "$SCENARIOS"                          # migration: "$SCENARIOS/shared" "$SCENARIOS/legacy"
   bash $KIT/bin/run.sh -w "$BASE" -s "$SIM" "$OUT/base.txt"     # detached, see above
   bash $KIT/bin/revert.sh -w "$BASE"; git worktree remove --force "$BASE"
   ```
   The three copied files are gitignored and needed for any build in a fresh worktree.
3. **After the change**, in your working worktree: apply the same scenario files (migration:
   `"$SCENARIOS/shared" "$SCENARIOS/seams"`), run to `after-1.txt`, then
   `diff.sh base.txt after-1.txt`.
   - A refactor or migration must give `IDENTICAL`.
   - An intended analytics change must show only the EVENT, NAV and STEP lines you meant to
     change. Account for every hunk in your report.
4. **Determinism**: run again to `after-2.txt`; `diff.sh after-1.txt after-2.txt` must say
   `IDENTICAL`.
5. **Negative check**: prove the capture can fail. Temporarily mutate the code under test (drop
   a `track` call, change a property value, create the companion outside the factory, or keep the
   presenter alive from a double), run, and confirm the diff (or a `LEAK` line) shows it. Undo
   the mutation and check `git diff` no longer contains it. Example: turning
   `proceedsOn: .completed` into `.confirmed` in `StartStakingConfirmAnalytics` drops one
   `staking_abandoned` line from `testA2_PoolConfirmFails` and nothing else.
6. **Revert** with `revert.sh` and confirm `git status` lists only your own change.

To check the kit itself: `apply.sh --examples`, run, and
`diff.sh --reference examples/staking-seams-pilot/expected.txt <out.txt>` gives `IDENTICAL` (87 scenarios,
164 events, 28 NAV lines). The Get TAO route in S17 opens funding before validation when the
stake exceeds the transferable balance. A fee shortfall still produces a validation event.
When a later change legitimately alters those five
screens' analytics or wiring, update the examples and re-record `expected.txt` in the same commit.

## Writing scenarios

- One class per feature, `final class <Feature>AnalyticsCaptureTests: AnalyticsCaptureTestCase {}`,
  with the tests in extensions spread over files of under 400 lines. The pilot is the exception:
  it keeps its original name `AnalyticsSeamsHarnessTests`, because the test names inside
  `expected.txt` carry the class name. Every file name must be
  unique within `novawalletTests`. XCTest runs tests alphabetically, so the capture lists them in
  that order (C10 before C2).
- `scenario({ makeFoo() }) { m in … }` records `make` as step 1 and the module release as the
  last step, so deinit events (abandoned funnels, closed banners) appear under `release`.
- **Drive actions as steps.** One `step("label") { … }` per user or system action, labelled by what
  happened (`"fee error"`, `"tap retry"`). A helper that delivers several interactor outputs is one
  step. An event that moves to another step therefore shows up as a diff.
- **Mirror the real ViewFactory object for object.** Same companion and tracker initialisers,
  same `ModuleSeamScope(observer:)`, the same seams in the same roles (`.anchor`, `.member`,
  `.weakMember`), the same factories, and the same wiring of `presenter.view`,
  `interactor.presenter`, `dataValidationFactory.view` and `analytics.source`. Replace only the
  view, the interactor and the wireframe. Read the ViewFactory next to your `make`; a divergence
  makes the capture prove nothing. Return
  `CaptureModule(view:presenterEntry:output:interactor:wireframe:presenter:companion:)`, where
  `presenterEntry` is the presenter's anchor seam (the presenter itself on a legacy screen) and
  `output` is what the interactor calls. For a migration this means two assemblies, one per
  commit (recipe step 1).
- **NAV lines for analytics values passed to child modules.** A wireframe double method that
  opens a child module records `CaptureRecorder.nav("<method> key=value …")` with every
  analytics-relevant argument (source, recommended id, tracker set or not). When the real
  wireframe derives such a value, expose the derivation as an internal static function and call
  it from the double; never copy the rule into the double. No child module is ever built.
- **Leak probe.** Always pass `presenter:` and `companion:` to `CaptureModule`. A survivor after
  release prints `LEAK presenter|companion` and fails the test.
- Doubles are hand-written and record their calls; wireframe doubles adopt
  `CaptureAlertPresenting`, view doubles subclass `CaptureViewDouble`. Fixtures are fixed values
  (chain name, price, amounts, ids, shown as short letters) so the stream is deterministic.
- Feed interactor outputs in the orders the real interactor produces, including errors, stale
  data and retries.

## Pitfalls from the pilot

- **Create companions and trackers inside the ViewFactory call**, that is inside the `make`
  closure. `FunnelTracker` reads `AnalyticsFacadeFactory.createDefault()` once, in its
  initialiser, and so does any companion that stores a tracker; one built in a fixture, a stored
  property or before `setUp` keeps the no-op facade (or a previous test's), and its events
  silently vanish. Companions that send through `AnalyticsTracking` call `createDefault()` at send
  time and are not affected, but the funnels they own are.
- **Alert closures and child-module delegates bypass seams.** A retry button runs the alert's
  closure directly, and a child module calls back through its delegate, not through a seam. Add
  scenarios for every retry action that re-runs work (a request, a validation, a confirm):
  `step("tap retry") { m.wireframe?.alerts.tapPrimary() }`, and drive captured child delegates
  the same way, so the events those paths send are captured under the right step.
- **A fresh-label wait must use `pgrep`, not an old log.** A log from an earlier run already
  ends with `EXITCODE:`.
