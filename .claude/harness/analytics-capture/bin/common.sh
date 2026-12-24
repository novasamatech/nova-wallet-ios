# Analytics capture kit: shared defaults for apply.sh, run.sh, diff.sh and revert.sh (sourced).
# Every default can be overridden with the CAPTURE_* variable next to it.

KIT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PYTHON="${CAPTURE_PYTHON:-$(command -v /usr/bin/python3 || command -v python3)}"
PROJECT="${CAPTURE_PROJECT:-novawallet.xcodeproj}"
SCHEME="${CAPTURE_SCHEME:-novawallet}"
TEST_TARGET="${CAPTURE_TEST_TARGET:-novawalletTests}"
TEST_GROUP_PATH="${CAPTURE_TEST_GROUP_PATH:-novawalletTests}"
FACADE_FILE="${CAPTURE_FACADE_FILE:-novawallet/Common/Services/Analytics/AnalyticsFacadeFactory.swift}"
SUBGROUP="AnalyticsCapture"
STATE_NAME=".capture-state"
EXAMPLES_DIR="$KIT_DIR/examples/staking-seams-pilot"

die() {
    echo "analytics-capture: $*" >&2
    exit 1
}

kit_py() {
    "$PYTHON" "$KIT_DIR/bin/kit.py" "$@"
}

# Prints the top level of the worktree given with -w, $CAPTURE_WORKTREE or the current directory.
resolve_worktree() {
    local dir="${1:-${CAPTURE_WORKTREE:-$PWD}}"
    git -C "$dir" rev-parse --show-toplevel 2>/dev/null || die "not inside a git worktree: $dir"
}

guard_main_checkout() {
    local git_dir common_dir
    git_dir="$(cd "$1" && cd "$(git rev-parse --git-dir)" && pwd -P)"
    common_dir="$(cd "$1" && cd "$(git rev-parse --git-common-dir)" && pwd -P)"

    if [ "$git_dir" = "$common_dir" ] && [ "${CAPTURE_ALLOW_MAIN_CHECKOUT:-0}" != "1" ]; then
        die "$1 is the main checkout; use a linked worktree (or set CAPTURE_ALLOW_MAIN_CHECKOUT=1)"
    fi
}
