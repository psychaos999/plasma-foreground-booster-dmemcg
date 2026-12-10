#!/usr/bin/env bash
# Show video memory charged to cgroups through the kernel dmem controller.
#
#   ./check-dmem.sh              # user session subtree (no root needed)
#   ./check-dmem.sh --all        # whole cgroup tree (root for other users)
#   ./check-dmem.sh <substr>     # only cgroups/regions matching substr
#   ./check-dmem.sh --low        # also show the dmem.low protection value
#
# Units are bytes in the kernel; MiB shown for reading.
set -euo pipefail

BASE=/sys/fs/cgroup
ROOT="$BASE/user.slice"
FILTER=
ALL=0
SHOW_LOW=0
for a in "$@"; do
    case "$a" in
        --all) ALL=1 ;;
        --low) SHOW_LOW=1 ;;
        -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
        *) FILTER="$a" ;;
    esac
done
(( ALL )) && ROOT="$BASE"

echo "capacity:"
cat "$BASE/dmem.capacity" 2>/dev/null || { echo "  dmem controller not available"; exit 1; }
echo
echo "total (root dmem.current):"
cat "$BASE/dmem.current" 2>/dev/null || true
echo
printf '%10s  %-12s  %s\n' "MiB" "region" "cgroup"

find "$ROOT" -maxdepth 8 -name dmem.current -readable 2>/dev/null | while read -r f; do
    cg="${f%/dmamem.current}"; cg="${f%/dmem.current}"
    [[ -n "$FILTER" && "$cg" != *"$FILTER"* ]] && continue
    awk -v cg="$cg" -v q="$FILTER" '
        NF == 2 && ($1 ~ q || q == "") && $2 + 0 > 0 {
            printf "%10.1f  %-12s  %s\n", $2 / 1048576, $1, cg
        }' "$f" 2>/dev/null
done | sort -rn | head -40

if (( SHOW_LOW )); then
    echo
    printf '%10s  %-12s  %s\n' "MiB(low)" "region" "cgroup"
    find "$ROOT" -maxdepth 8 -name dmem.low -readable 2>/dev/null | while read -r f; do
        cg="${f%/dmem.low}"
        [[ -n "$FILTER" && "$cg" != *"$FILTER"* ]] && continue
        awk -v cg="$cg" '
            NF == 2 && $2 + 0 > 0 {
                printf "%10.1f  %-12s  %s\n", $2 / 1048576, $1, cg
            }' "$f" 2>/dev/null
    done | sort -rn | head -40
fi
