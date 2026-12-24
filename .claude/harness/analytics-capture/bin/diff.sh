#!/bin/bash
# Usage: diff.sh [--reference] <before.txt> <after.txt>
# Prints both captures' counts, then IDENTICAL, or the changed scenarios and a unified diff.
# Exit 0: byte-identical and no LEAK line in <after.txt>. Exit 1: DIFFERENT or LEAK lines.
# Exit 2: REFUSED, when a capture has no scenarios or its run log (<name>.log next to it) is
# missing or does not end with EXITCODE:0. --reference lets a committed <before.txt> (such as
# examples/*/expected.txt) have no run log; a log next to it must still end with EXITCODE:0.

set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

reference=()

refuse() {
    echo "REFUSED: $*" >&2
    exit 2
}

if [ "${1:-}" = "--reference" ]; then
    reference=(--reference)
    shift
fi

[ $# -eq 2 ] || refuse "usage: diff.sh [--reference] <before.txt> <after.txt>"
[ -f "$1" ] || refuse "no such capture: $1"
[ -f "$2" ] || refuse "no such capture: $2"

kit_py diff ${reference[@]+"${reference[@]}"} "$1" "$2"
