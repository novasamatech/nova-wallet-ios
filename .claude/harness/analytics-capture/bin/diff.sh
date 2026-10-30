#!/bin/bash
# Usage: diff.sh <before.txt> <after.txt>
# Prints both captures' counts, then IDENTICAL, or the changed scenarios and a unified diff.
# Exits 0 only when the captures are byte-identical and <after.txt> has no LEAK line.

set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

[ $# -eq 2 ] || die "usage: diff.sh <before.txt> <after.txt>"
[ -f "$1" ] || die "no such capture: $1"
[ -f "$2" ] || die "no such capture: $2"

kit_py diff "$1" "$2"
