# Analytics capture kit

Compare ordered events and child navigation before and after a screen change. The kit also
checks that the presenter and analytics companion are released. Use a linked Git worktree
configured for [simulator builds](../../docs/code/build-and-tooling.md).

## Run the staking example

From a clean worktree, set `SIM` to an available simulator UDID from
`xcrun simctl list devices available`. The commands use a temporary output directory.

```bash
KIT="$PWD/.claude/harness/analytics-capture"
OUT="$(mktemp -d)"
(
  set -e
  bash "$KIT/bin/apply.sh" -w "$PWD" --examples
  trap 'bash "$KIT/bin/revert.sh" -w "$PWD"' EXIT
  bash "$KIT/bin/run.sh" -w "$PWD" -s "$SIM" "$OUT/staking.txt"
  bash "$KIT/bin/diff.sh" --reference \
    "$KIT/examples/staking-seams-pilot/expected.txt" "$OUT/staking.txt"
)
git status --short
```

Expect `IDENTICAL` with 87 scenarios, 164 events, 28 navigation records and no leaks.
In S17 a stake above the transferable balance opens Get TAO. When the balance covers the
stake but falls short of the fee, validation still runs. Update the example and reference together only after
reviewing an intentional behavior change.

**Always revert before committing.** `apply.sh` adds `novawalletTests/AnalyticsCapture/`,
registers its sources in the Xcode project and adds a `captureFacade` hook to
`AnalyticsFacadeFactory.swift`. The trap runs `revert.sh` even if a test fails. If interrupted,
run `bash "$KIT/bin/revert.sh" -w "$PWD"` again. Check that the folder, `CA97C0DE` project
entries and hook are gone. Revert reports whether both files match their original copies.

## Check a migration

1. Keep the kit path absolute. Create a second linked worktree at the pre-change commit
   and configure both worktrees for the same simulator. Run the scripts from the kit
   checkout even when the older commit lacks the kit.
2. Keep the test names, steps, fixtures and inputs identical. In the baseline assembly,
   pass the presenter as the entry point and output with `companion: nil`. In the new
   assembly, mirror the [ViewFactory wiring](../../docs/code/analytics.md#wire-the-screen).
   Use separate directories for the two assemblies and any doubles whose protocols changed.
3. Replace `--examples` with paths to the shared scenarios and the matching assembly.
   Run the apply, run and revert cycle for each worktree using its path with `-w`.
   Give each run a fresh output name. Avoid editing the worktree until the run finishes.
4. Compare the captures with `bash "$KIT/bin/diff.sh" "$OUT/before.txt" "$OUT/after.txt"`.
   A migration must be identical. Explain every expected change for a feature update.
   Repeat the new run to check determinism. To check detection, temporarily omit a tracked
   event, confirm the diff catches it, then undo the change.

## Write a scenario

- Subclass `AnalyticsCaptureTestCase`. Use `scenario({ makeModule() })` with a `CaptureModule`.
  Build the companion, scope and trackers inside the closure so they use the capture facade.
  Pass both presenter and companion for the leak check.
- Replace the view, interactor and wireframe with doubles. See
  [the staking examples](examples/staking-seams-pilot/) for `CaptureViewDouble` and
  `CaptureAlertPresenting`. Use fixed fixtures and unique Swift filenames.
- Wrap each action in `step("label")`. Drive success, failure, dismissal, validation stops,
  retries and child delegates in the order the app receives them. Record child navigation
  with `CaptureRecorder.nav` and reuse the real wireframe’s analytics argument mapping.
- Use `run.sh -c TestClass` to select classes and `-d <path>` to choose DerivedData.
  The script builds for testing and runs the selected classes serially.

## Read the result

`diff.sh` returns 0 for identical captures, 1 for differences or leaks, and 2 for invalid
inputs. Keep each `.log` beside its `.txt`. The log must end in `EXITCODE:0` and the capture
must contain scenarios. Only a committed baseline may omit the log with `--reference`.
For a failed run, inspect its log for build errors, assertions and `LEAK` records.
