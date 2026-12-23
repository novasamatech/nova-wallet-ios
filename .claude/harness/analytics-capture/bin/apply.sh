#!/bin/bash
# Usage: apply.sh [-w <worktree>] [--examples] [<scenario.swift | scenario-dir>]...
# Copies core/*.swift (plus the pilot examples with --examples, plus your scenario files) into
# <worktree>/novawalletTests/AnalyticsCapture, registers them in the novawalletTests target and
# adds the capture facade hook to AnalyticsFacadeFactory. Undo with revert.sh; never commit while applied.

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

worktree_arg=""
with_examples=0
inputs=()

while [ $# -gt 0 ]; do
    case "$1" in
        -w) worktree_arg="$2"; shift 2 ;;
        --examples) with_examples=1; shift ;;
        -h | --help) sed -n '2,5p' "$0"; exit 0 ;;
        *) inputs+=("$1"); shift ;;
    esac
done

W="$(resolve_worktree "$worktree_arg")"
guard_main_checkout "$W"

DEST="$W/$TEST_GROUP_PATH/$SUBGROUP"
STATE="$DEST/$STATE_NAME"
PBXPROJ="$W/$PROJECT/project.pbxproj"
FACADE="$W/$FACADE_FILE"

[ ! -e "$DEST" ] || die "already applied in $W; run revert.sh first"

[ -f "$PBXPROJ" ] || die "no $PROJECT in $W"
[ -f "$FACADE" ] || die "no $FACADE_FILE in $W"
kit_py pbx-check "$PBXPROJ" || die "kit entries are already in $PBXPROJ; run revert.sh first"
kit_py hook-check "$FACADE" || die "the capture facade hook is already in $FACADE_FILE; run revert.sh first"

files=("$KIT_DIR"/core/*.swift)

if [ "$with_examples" = 1 ]; then
    files+=("$EXAMPLES_DIR"/*.swift)
fi

for input in ${inputs[@]+"${inputs[@]}"}; do
    if [ -d "$input" ]; then
        found=$(find "$input" -maxdepth 1 -name '*.swift' | sort)
        [ -n "$found" ] || die "no .swift files in $input"
        while IFS= read -r file; do files+=("$file"); done <<< "$found"
    elif [ -f "$input" ] && [ "${input##*.}" = "swift" ]; then
        files+=("$input")
    else
        die "not a .swift file or directory: $input"
    fi
done

names=()
for file in "${files[@]}"; do
    name="$(basename "$file")"
    for seen in ${names[@]+"${names[@]}"}; do
        [ "$seen" = "$name" ] && die "two sources are named $name"
    done
    clash=$(find "$W/$TEST_GROUP_PATH" -name "$name" -not -path "$DEST/*" | head -1)
    [ -z "$clash" ] || die "$name clashes with $clash"
    names+=("$name")
done

rollback() {
    cp "$STATE/project.pbxproj.orig" "$PBXPROJ"
    cp "$STATE/facade.swift.orig" "$FACADE"
    rm -rf "$DEST"
    die "apply failed; $W is back to its pre-apply state"
}

mkdir -p "$STATE"
cp "$PBXPROJ" "$STATE/project.pbxproj.orig"
cp "$FACADE" "$STATE/facade.swift.orig"
printf '%s\n' "${names[@]}" > "$STATE/files.txt"

cp "${files[@]}" "$DEST/" || rollback
kit_py hook-add "$FACADE" || rollback
kit_py pbx-add "$PBXPROJ" "$TEST_TARGET" "$TEST_GROUP_PATH" "$SUBGROUP" "${names[@]}" || rollback
plutil -lint "$PBXPROJ" > /dev/null || rollback

echo "applied ${#names[@]} files to $DEST"
echo "capture classes: $(grep -hoE 'class [A-Za-z0-9_]+: AnalyticsCaptureTestCase' "$DEST"/*.swift | awk '{print $2}' | tr -d ':' | tr '\n' ' ')"
echo "revert with: $KIT_DIR/bin/revert.sh -w $W"
