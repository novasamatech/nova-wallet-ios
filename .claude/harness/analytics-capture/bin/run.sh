#!/bin/bash
# Usage: run.sh [-w <worktree>] [-s <simulator-udid>] [-d <derived-data>] [-c <TestClass>]... <out.txt>
# Builds for testing, then runs only the applied capture classes (every AnalyticsCaptureTestCase
# subclass, or each -c). Writes the capture to <out.txt> and the raw log to <out>.log, whose last
# line is EXITCODE:<n>. Run it detached and wait for that line; use a new <out> name for every run.

set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

worktree_arg=""
simulator="${CAPTURE_SIMULATOR:-}"
derived_data="${CAPTURE_DERIVED_DATA:-}"
classes=()
out=""

while [ $# -gt 0 ]; do
    case "$1" in
        -w) worktree_arg="$2"; shift 2 ;;
        -s) simulator="$2"; shift 2 ;;
        -d) derived_data="$2"; shift 2 ;;
        -c) classes+=("$2"); shift 2 ;;
        -h | --help) sed -n '2,5p' "$0"; exit 0 ;;
        *) out="$1"; shift ;;
    esac
done

[ -n "$out" ] || die "missing <out.txt>"
mkdir -p "$(dirname "$out")"
out="$(cd "$(dirname "$out")" && pwd)/$(basename "$out")"
log="${out%.txt}.log"
: > "$log"
: > "$out"

finish() {
    echo "EXITCODE:$1" >> "$log"
    exit "$1"
}

fail_run() {
    echo "analytics-capture: $*" | tee -a "$log" >&2
    finish 2
}

W="$(resolve_worktree "$worktree_arg")" || fail_run "not a git worktree"
DEST="$W/$TEST_GROUP_PATH/$SUBGROUP"
[ -d "$DEST" ] || fail_run "the kit is not applied in $W; run apply.sh first"

if [ ${#classes[@]} -eq 0 ]; then
    while IFS= read -r name; do
        [ -n "$name" ] && classes+=("$name")
    done <<< "$(grep -hoE 'class [A-Za-z0-9_]+: AnalyticsCaptureTestCase' "$DEST"/*.swift | awk '{print $2}' | tr -d ':')"
fi

[ ${#classes[@]} -gt 0 ] || fail_run "no AnalyticsCaptureTestCase subclass in $DEST"

if [ -z "$simulator" ]; then
    simulator="$(xcrun simctl list devices booted | grep -oE '[0-9A-F]{8}-([0-9A-F]{4}-){3}[0-9A-F]{12}' | head -1)"
fi

[ -n "$simulator" ] || fail_run "no simulator: pass -s <udid> or boot one"
xcrun simctl boot "$simulator" > /dev/null 2>&1
xcrun simctl bootstatus "$simulator" -b > /dev/null 2>&1

[ -n "$derived_data" ] || derived_data="$HOME/Library/Developer/Xcode/DerivedData/analytics-capture-$(basename "$W")"

xc=(
    -project "$PROJECT" -scheme "$SCHEME" -configuration Debug
    -destination "id=$simulator" -derivedDataPath "$derived_data"
    -skipPackagePluginValidation -skipMacroValidation
)

only=()
for class in "${classes[@]}"; do
    only+=("-only-testing:$TEST_TARGET/$class")
done

cd "$W" || fail_run "cannot enter $W"

{
    echo "RUN worktree=$W head=$(git rev-parse --short HEAD) simulator=$simulator"
    echo "RUN derivedData=$derived_data classes=${classes[*]}"
    echo "RUN build-for-testing"
} >> "$log"

RUN_IN_CI=true xcodebuild build-for-testing "${xc[@]}" RUN_IN_CI=true >> "$log" 2>&1
code=$?

if [ $code -eq 0 ]; then
    echo "RUN test-without-building" >> "$log"
    RUN_IN_CI=true xcodebuild test-without-building "${xc[@]}" -parallel-testing-enabled NO "${only[@]}" >> "$log" 2>&1
    code=$?

    awk 'found; /^RUN test-without-building$/ { found = 1 }' "$log" | sed -n 's/.*\[analytics-capture\] //p' > "$out"
fi

summary="CAPTURE scenarios=$(grep -c '^## ' "$out") events=$(grep -c '^EVENT ' "$out") nav=$(grep -c '^NAV ' "$out") leaks=$(grep -c '^LEAK ' "$out") out=$out"
echo "$summary" >> "$log"
echo "$summary"
finish $code
