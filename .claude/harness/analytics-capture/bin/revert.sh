#!/bin/bash
# Usage: revert.sh [-w <worktree>]
# Removes everything apply.sh added: the kit's pbxproj entries, the capture facade hook and
# novawalletTests/AnalyticsCapture. Edits made to those two files while applied are kept.
# Safe to run twice.

set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

worktree_arg=""

while [ $# -gt 0 ]; do
    case "$1" in
        -w) worktree_arg="$2"; shift 2 ;;
        -h | --help) sed -n '2,5p' "$0"; exit 0 ;;
        *) die "unknown argument: $1" ;;
    esac
done

W="$(resolve_worktree "$worktree_arg")"
DEST="$W/$TEST_GROUP_PATH/$SUBGROUP"
STATE="$DEST/$STATE_NAME"
PBXPROJ="$W/$PROJECT/project.pbxproj"
FACADE="$W/$FACADE_FILE"
status=0
reverted=0

if ! kit_py pbx-check "$PBXPROJ"; then
    kit_py pbx-remove "$PBXPROJ" || status=1
    reverted=1
fi

if ! kit_py hook-check "$FACADE"; then
    kit_py hook-remove "$FACADE" || status=1
    reverted=1
fi

if [ -d "$STATE" ]; then
    for pair in "project.pbxproj.orig:$PBXPROJ" "facade.swift.orig:$FACADE"; do
        copy="$STATE/${pair%%:*}"
        file="${pair#*:}"
        if cmp -s "$copy" "$file"; then
            echo "$(basename "$file"): identical to the pre-apply copy"
        else
            echo "$(basename "$file"): differs from the pre-apply copy (edits made while applied are kept)"
        fi
    done
fi

if [ -e "$DEST" ]; then
    rm -rf "$DEST"
    echo "removed $DEST"
    reverted=1
fi

plutil -lint "$PBXPROJ" > /dev/null || status=1
[ "$reverted" = 1 ] || echo "nothing to revert in $W"

echo "git status:"
git -C "$W" status --short
exit $status
