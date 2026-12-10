#!/usr/bin/env bash
# Confirm that the window currently focused in KWin has the dmem guard the
# foreground booster is supposed to write for it.
#
#   ./verify-foreground.sh
#
# Exits 0 when the focused app's cgroup carries dmem.low == dmem.capacity for
# every GPU region, 1 otherwise.
set -euo pipefail
export LC_ALL=C

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CAP_FILE=/sys/fs/cgroup/dmem.capacity
fail=0
ok()   { printf '  ok    %s\n' "$*"; }
bad()  { printf '  FAIL  %s\n' "$*"; fail=1; }
warn() { printf '  warn  %s\n' "$*"; }

[[ -r "$CAP_FILE" ]] || { echo "dmem controller unavailable ($CAP_FILE missing)"; exit 1; }

echo "== kernel regions =="
cap="$(cat "$CAP_FILE")"
echo "$cap" | sed 's/^/  /'

# ---- active window pid, straight from KWin ----
out="$(mktemp)"
python3 "$HERE/probe-active-pid.py" >"$out" 2>/dev/null &
probe=$!
for _ in $(seq 1 30); do
    busctl --user status org.dsh.ForegroundProbe >/dev/null 2>&1 && break
    sleep 0.1
done
sid="$(busctl --user call org.kde.KWin /Scripting org.kde.kwin.Scripting \
        loadScript s "$HERE/kwin-report-pid.js" 2>/dev/null | awk '{print $2}' || true)"
busctl --user call org.kde.KWin /Scripting/Script"$sid" org.kde.kwin.Script run >/dev/null 2>&1 || true
for _ in $(seq 1 50); do [[ -s "$out" ]] && break; sleep 0.1; done
pid="$(head -1 "$out" 2>/dev/null || true)"
kill "$probe" 2>/dev/null || true
wait "$probe" 2>/dev/null || true
rm -f "$out"

[[ "$pid" =~ ^[0-9]+$ ]] || { bad "could not read the active window pid from KWin"; exit 1; }
(( pid > 0 )) || { bad "no active window (focus the app and retry)"; exit 1; }
echo
echo "== focused window =="
echo "  pid     $pid"
echo "  cmdline $(tr '\0' ' ' </proc/"$pid"/cmdline 2>/dev/null || echo '?')"

# ---- resolve pid -> systemd unit -> ControlGroup, exactly like the booster ----
unit_path="$(busctl --user call org.freedesktop.systemd1 /org/freedesktop/systemd1 \
             org.freedesktop.systemd1.Manager GetUnitByPID u "$pid" 2>/dev/null \
             | awk '{print $2}' | tr -d '"' || true)"
if [[ -z "$unit_path" ]]; then
    bad "pid $pid is not inside a systemd unit (not boostable: launch it as an app scope)"
    exit 1
fi
unit_esc="${unit_path##*/unit/}"
unit="$(python3 -c 'import re,sys; print(re.sub(r"_([0-9a-f]{2})", lambda m: chr(int(m.group(1), 16)), sys.argv[1]))' "$unit_esc")"
cg="$(systemctl --user show -p ControlGroup --value "$unit" 2>/dev/null || true)"
[[ -n "$cg" ]] || { bad "cannot read ControlGroup of $unit"; exit 1; }
dir="/sys/fs/cgroup$cg"

echo "  unit    $unit"
echo "  cgroup  $cg"

if [[ "$(systemctl --user is-active plasma-foreground-booster.service 2>/dev/null)" != "active" ]]; then
    warn "plasma-foreground-booster.service is not active"
fi

# ---- guard: dmem.low must equal the capacity of every region ----
# NOTE: this is the *configured* best-effort protection, not a measured
# boundary. What it is worth is capped by every ancestor's dmem.low, which the
# next block checks - a full leaf under zeroed ancestors protects nothing.
echo
echo "== guard (dmem.low, configured best-effort protection) =="
while read -r region bytes; do
    [[ -z "$region" ]] && continue
    val="$(awk -v r="$region" '$1==r {print $2}' "$dir/dmem.low" 2>/dev/null || true)"
    [[ -n "$val" ]] || val="(missing)"
    if [[ "$val" == "$bytes" ]]; then
        ok "$region = $val = cgroup-allocatable capacity (leaf guard set)"
    else
        bad "$region = $val, expected $bytes"
    fi
done <<<"$cap"

# ---- ancestors: effective dmem.low is capped by every ancestor ----
# memory.low semantics, which dmem.low copies: "When the reclaim targets
# ancestors of A, the effective protection of B is capped by the protection
# value configured for A (and any other intermediate ancestors ...)".
echo
echo "== effective protection chain (ancestor dmem.low) =="
anc="$cg"
ancestors=("$dir")
while [[ "$anc" == */* ]]; do
    anc="${anc%/*}"
    [[ -z "$anc" ]] && break          # reached the root cgroup, which has no dmem.low
    ancestors+=("/sys/fs/cgroup$anc")
    f="/sys/fs/cgroup$anc/dmem.low"
    if [[ ! -r "$f" ]]; then
        bad "$anc: no dmem.low - protection from below is capped at 0 here"
        continue
    fi
    while read -r region bytes; do
        [[ -z "$region" ]] && continue
        v="$(awk -v r="$region" '$1==r {print $2+0}' "$f" 2>/dev/null || echo 0)"
        if (( v == 0 )); then
            bad  "$anc: $region = 0 (caps everything below at 0)"
        elif (( v < bytes )); then
            warn "$anc: $region = $v < capacity $bytes (partial cap)"
        else
            ok   "$anc: $region = $v"
        fi
    done <<<"$cap"
done

# ---- usage actually charged to the cgroup ----
echo
echo "== charged usage (dmem.current) =="
while read -r region bytes; do
    [[ -z "$region" ]] && continue
    val="$(awk -v r="$region" '$1==r {print $2+0}' "$dir/dmem.current" 2>/dev/null || echo 0)"
    printf '  %-40s %10.1f MiB\n' "$region" "$(awk -v v="$val" 'BEGIN{print v/1048576}')"
    (( val > 0 )) || warn "$region charges 0 bytes - the driver is not accounting this app"
done <<<"$cap"

# ---- sanity of the other knobs ----
echo
echo "== other dmem knobs =="
for f in max min; do
    v="$(cat "$dir/dmem.$f" 2>/dev/null | tr '\n' ' ')"
    printf '  %-8s %s\n' "dmem.$f" "$v"
done

# ---- guards left on anything that is not the focused app's own chain ----
echo
echo "== other cgroups with a guard (stale = not the focused window's chain) =="
found=0
while IFS= read -r f; do
    cg2="${f%/dmem.low}"
    skip=0
    for a in "${ancestors[@]}"; do
        [[ "$cg2" == "$a" ]] && { skip=1; break; }
    done
    (( skip )) && continue
    [[ "$cg2" == *"/app.slice/"* ]] || continue
    rows="$(awk -v cg="$cg2" 'NF==2 && $2+0>0 {printf "  %s  %s %s\n", cg, $1, $2}' "$f" 2>/dev/null)"
    [[ -n "$rows" ]] || continue
    printf '%s\n' "$rows"
    found=1
done < <(find /sys/fs/cgroup/user.slice -maxdepth 8 -name dmem.low -readable 2>/dev/null)
(( found )) || echo "  (none - no stale guards)"

echo
if (( fail )); then
    echo "RESULT: FAIL"
    exit 1
fi
echo "RESULT: PASS - focused app carries the full-capacity dmem.low guard (leaf + ancestor chain)"
