# plasma-foreground-booster-dmemcg — Fedora build

Plasma 6 foreground-VRAM booster built from upstream KDE KCGroups + the
`dmemcg` fork. Built, installed and verified on this machine against the
**NVIDIA dGPU** (`RTX 4060 Laptop`, open kernel module `620.85.02`) on
Fedora 46 Rawhide.

This is the KDE counterpart of Valve/Natalie Vock's dmem-cgroup VRAM
prioritisation: it does not cap VRAM, it makes the foreground app's GPU
allocations the **last to be evicted**, so background apps lose their buffers
first.

## Sources (pinned)

Upstream: <https://github.com/pixelcluster/kcgroups>, branch `dmemcg`.

| What                                                 | Tag                                | Commit                                     | Tarball                                           | sha256                                                             |
| ---------------------------------------------------- | ---------------------------------- | ------------------------------------------ | ------------------------------------------------- | ------------------------------------------------------------------ |
| `kcgroups-dmemcg` (KF5CGroups library, dmem support) | `kcgroups-dmemcg-experimental-0.2` | `d106f1c8f44c1f231a9050b2bf82a34bb7d5db32` | `sources/kcgroups-dmemcg-experimental-0.2.tar.gz` | `a080599d47ef4f2f95c266b1973e043bd0a632306beb3005e1f7ea616f4a8424` |
| `plasma-foreground-booster` (the daemon)             | `booster-dmemcg-experimental-0.2`  | `295961729f8eccbbbd2b81af12f04291318225fa` | `sources/booster-dmemcg-experimental-0.2.tar.gz`  | `837ed0a5bbacf4c5a321d89319ac8f176c4de6612938fb1c24c044db7787eaff` |

Direct download URLs:

- <https://github.com/pixelcluster/kcgroups/archive/refs/tags/kcgroups-dmemcg-experimental-0.2.tar.gz>
- <https://github.com/pixelcluster/kcgroups/archive/refs/tags/booster-dmemcg-experimental-0.2.tar.gz>

Packaging references (what other distros do, useful when converting to a spec):

- Terra (Fedora RPM): `kcgroups-dmemcg.spec` packages both the library and the
  `plasma-foreground-booster-dmemcg` subpackage —
  <https://github.com/terrapkg/packages/blob/frawhide/anda/system/kcgroups-dmemcg/kcgroups-dmemcg.spec>
- Gentoo GURU: `kde-misc/plasma-foreground-booster-dmemcg` 0.1 —
  <http://data.gpo.zugaina.org/guru/kde-misc/plasma-foreground-booster-dmemcg/plasma-foreground-booster-dmemcg-0.1.ebuild>
- AUR: `plasma-foreground-booster-dmemcg` / `plasma-foreground-booster`

Note: `plasma-vram-booster` (COPR `sachesi/personal-builds`, source
<https://github.com/sachesi/plasma-vram-booster>) is a _different_ project
(Rust daemon + KWin script). Its README states NVIDIA is "untested, likely
unsupported (no dmemcg)" — that is not accurate for driver >= 615.71.09, but
this build uses the KDE kcgroups one, which works on the NVIDIA dGPU here.

## Local patches

The pinned tarballs stay byte-identical to upstream; `build-fedora.sh` applies
`patches/<tree>/*.patch` to the extracted tree right after unpacking
(`<tree>` is `kcgroups` or `booster`, patch paths are relative to the tree root,
applied with `patch -p1`).

| Patch | Fix |
|---|---|
| `patches/booster/0001-guard-ancestor-slices.patch` | The booster wrote `dmem.low` only into the focused unit's own cgroup, so an app nested in an intermediate slice (`app-<id>.slice`: Steam games, VS Code, Chromium) had its guard capped at `0` by that slice. The patch writes the guard into every ancestor below `app.slice` as well, enables the `dmem` controller in those slices so their children actually have a `dmem.low` file, retries a failed write for a few seconds, and zeroes the guard of a slice that is no longer on the focused app's chain. |

Nothing else is patched; remove the file and rebuild to get stock behaviour.

## Host prerequisites already satisfied here

| Component                            | State on this machine                                                                                                                                    |
| ------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Kernel with `dmem` cgroup controller | `7.4.0-0.rc6.fc46`, `CONFIG_CGROUP_DMEM=y`                                                                                                               |
| `/sys/fs/cgroup/dmem.*`              | present; user session cgroups carry `dmem.low`, `dmem.max`, `dmem.min`, `dmem.current`                                                                   |
| `dmemcg-booster`                     | `0.1.3-2.fc46` (COPR `sachesi/personal-builds`); **system and user units active** — this is what keeps `dmem` propagated into `app.slice` and user-owned |
| NVIDIA driver                        | open kernel module `620.85.02`; cgroups memory partitioning was added by NVIDIA in **615.71.09**                                                         |
| GPU region exposed                   | `/sys/fs/cgroup/dmem.capacity` → `nvidia/00000000:01:00.0/vidmem 8585740288`                                                                             |
| Plasma                               | 6.8.x; apps run in `app-*.scope` units, required for the booster to find them                                                                            |
| `plasma-workspace.target`            | already has `Wants=plasma-foreground-booster.service`                                                                                                    |

If `dmemcg-booster` is missing:

```
sudo dnf copr enable sachesi/personal-builds
sudo dnf install dmemcg-booster
sudo systemctl enable --now dmemcg-booster-system.service
systemctl --user enable --now dmemcg-booster-user.service
```

Build dependencies:

```
sudo dnf install cmake gcc gcc-c++ extra-cmake-modules qt6-qtbase-devel \
    kf6-kconfig-devel kf6-kdbusaddons-devel kf6-kwindowsystem-devel \
    plasma-workspace-devel
```

## Build + install

```
./build-fedora.sh            # user-local install into ~/.local (no root)
./build-fedora.sh --system   # system install into /usr (root)
```

The user-local path installs:

- `~/.local/bin/foreground_booster`
- `~/.local/lib64/libKF5CGroups.so.5.73.0` (+ cmake config, headers)
- `~/.local/lib/systemd/user/plasma-foreground-booster.service`
- `~/.local/share/{applications,autostart}/org.kde.foreground-booster.desktop`
- copies the unit to `~/.config/systemd/user/` and reloads systemd

Then:

```
systemctl --user restart plasma-foreground-booster.service
systemctl --user status  plasma-foreground-booster.service
```

The unit is pulled in at login by `plasma-workspace.target`
(`Wants=plasma-foreground-booster.service`), gated by
`ExecCondition=/usr/bin/kde-systemd-start-condition --condition "kcgroupsrc:Foreground Booster:autostart:true"`.

## Verified run (NVIDIA dGPU)

Ran `vkcube` (Vulkan, NVIDIA) inside its own systemd app scope:

```
$ systemd-run --user --scope --unit=vkcube-test vkcube
$ cat /sys/fs/cgroup/.../app.slice/vkcube-test.scope/dmem.current
nvidia/00000000:01:00.0/vidmem 8781568
$ cat /sys/fs/cgroup/.../app.slice/vkcube-test.scope/dmem.low
nvidia/00000000:01:00.0/vidmem 8585740288
```

- `dmem.current` proves the NVIDIA driver charges the app's VRAM to its cgroup.
- `dmem.low` (full `vidmem` capacity) proves the booster boosted the focused app.
- Focusing Konsole instead reset `vkcube-test` to 0 and boosted Konsole; focusing
  vkcube again flipped it back. The previous app is always reset to 0.

## Confirm the focused app's guard

While the app/game is focused:

```
./verify-foreground.sh
```

It asks KWin for the active window PID (`probe-active-pid.py` + `kwin-report-pid.js`),
resolves it the same way the booster does (systemd `GetUnitByPID` → `ControlGroup`),
then checks:

- `dmem.low` for every GPU region equals the full `dmem.capacity` (the leaf guard),
- **every ancestor's `dmem.low` up to the root also carries protection** — this is
  what makes the leaf guard mean anything (see [Effective protection](#effective-protection)),
- `dmem.current` is non-zero (driver is actually charging the app),
- `dmem.max`/`dmem.min` are untouched (`max` / `0`),
- every other app scope still carrying a non-zero guard (stale guards).

Sample, against a pass-through app (a plain `app-*.scope` directly under `app.slice`):

```
== focused window ==
  pid     44186
  cmdline /usr/bin/vkcube
  unit    vkcube-verify.scope
  cgroup  /user.slice/.../app.slice/vkcube-verify.scope
== guard (dmem.low, configured best-effort protection) ==
  ok    nvidia/00000000:01:00.0/vidmem = 8585740288 = cgroup-allocatable capacity (leaf guard set)
== effective protection chain (ancestor dmem.low) ==
  ok    /user.slice/.../app.slice: nvidia/00000000:01:00.0/vidmem = 8585740288
  ok    /user.slice/.../user@1000.service: nvidia/00000000:01:00.0/vidmem = 8585740288
  ok    /user.slice/user-1000.slice: nvidia/00000000:01:00.0/vidmem = 8585740288
  ok    /user.slice: nvidia/00000000:01:00.0/vidmem = 8585740288
== charged usage (dmem.current) ==
  nvidia/00000000:01:00.0/vidmem                  8.4 MiB
RESULT: PASS - focused app carries the full-capacity dmem.low guard (leaf + ancestor chain)
```

A `0.0 MiB` charge is a warning, not a failure: the app may simply not have
allocated VRAM yet, or the driver is not accounting it. A guard left on another
scope means the booster is not following focus for it (e.g. stale from before a
daemon restart) — it is harmless protection, but it is not the focused app.

### Effective protection

`dmem.low` copies the `memory.low` semantics (`Documentation/admin-guide/cgroup-v2.rst`,
DMEM): it is _best-effort protection_, never a cap, and its effect is **capped by
every ancestor's `dmem.low`** — "when the reclaim targets ancestors of A, the
effective protection of B is capped by the protection value configured for A (and
any other intermediate ancestors)". Consequences:

- `plasma-foreground-booster` writes the focused unit's own cgroup **and every
  ancestor below `app.slice`** (see
  [`patches/booster/0001-guard-ancestor-slices.patch`](patches/booster/0001-guard-ancestor-slices.patch));
  the ancestors from `app.slice` upwards are written by the separate
  `dmemcg-booster-user.service` (Valve's `dmemcg-booster`, both units enabled:
  `dmemcg-booster-system.service` + `dmemcg-booster-user.service`). Stop that
  daemon and this script fails, correctly, with the leaf guard still in place.
- Steam and KDE group some apps in a nested `app-<id>.slice` —
  `app-2163324753.slice` for a Steam game (`app-steam-app2163324753-83276.scope`
  below it), VS Code, Chromium — so the app's `app-*.scope` hangs one level deeper
  than `app.slice`. `dmemcg-booster` propagates only up to `app.slice`, which left
  that intermediate slice at `0` and capped the leaf guard at `0` for app-vs-app
  competition — the booster's main use case. That was a real defect: on a Steam
  game the script reported
  `FAIL /user.slice/.../app-app2163324753.slice: nvidia/... = 0 (caps everything below at 0)`.
  The local patch fixes it: the same full-capacity guard goes into every
  intermediate slice, back to `0` when focus leaves that subtree.
- A slice's children only get a `dmem.low` file once `dmem` is enabled in the
  slice's `cgroup.subtree_control`. A freshly created `app-<id>.slice` has none,
  and `dmemcg-booster` enables it about a second later — while the game's window is
  already focused. The patch enables `+dmem` itself before writing and retries a
  failed write (10 × 300 ms).
- A missing ancestor `dmem.low` (root cgroup has none) is reported as a failure
  only for non-root levels.

Verified 2026-12-10 by forcing `app.slice/dmem.low` to `0` with
`dmemcg-booster-user.service` stopped: leaf `ok`, chain `FAIL`, `RESULT: FAIL`;
restarting the daemon restores `app.slice` on its own.

Manual equivalent, without the script:

```
pid=5822   # pid of the focused app
unit=$(busctl --user call org.freedesktop.systemd1 /org/freedesktop/systemd1 \
        org.freedesktop.systemd1.Manager GetUnitByPID u "$pid" \
        | sed 's|.*/unit/||;s/"//g;s/_2d/-/g;s/_2e/./g;s/_40/@/g')
cg=$(systemctl --user show -p ControlGroup --value "$unit")
cat /sys/fs/cgroup$cg/dmem.low      # guard: must equal dmem.capacity
cat /sys/fs/cgroup$cg/dmem.current  # must be > 0 once the app uses the GPU
cat /sys/fs/cgroup/dmem.capacity    # reference values
```

## How it works

1. `foreground_booster` subscribes to KWin's task model (`PW::LibTaskManager`)
   and watches the active window.
2. On focus change it resolves the app PID to its systemd unit
   (`GetUnitByPID`) — i.e. the app's `app-*.scope`.
3. It writes `dmem.low` inside that scope's cgroup **and inside every intermediate
   slice between it and `app.slice`** (so a Steam game in
   `app-2163324753.slice/app-steam-app<id>.scope` is fully protected), one line
   per GPU memory region read from `/sys/fs/cgroup/dmem.capacity` at startup
   (`nvidia/<pci>/vidmem <capacity>` here, `drm/<pci>/vram0` on AMD/Intel). It
   enables `dmem` in a slice's `cgroup.subtree_control` first if the slice's
   children have no `dmem.low` file yet.
4. The previous app's `dmem.low` (scope and the slices only it was using) is
   reset to 0.
5. It also bumps the app's CPU weight (`CPUWeight=10000`, configurable).

Because `dmem.low` is the memory-controller "best effort protection" semantics
(hierarchical, see `Documentation/admin-guide/cgroup-v2.rst`), the foreground
app's allocations are reclaimed last when VRAM is under pressure — provided the
ancestor chain above the app is protected as well (see
[Effective protection](#effective-protection)). The value written is the
cgroup-allocatable capacity (`dmem.capacity`), which is what the kernel is
willing to hand to cgroups, not the card's physical VRAM size.

Config: `~/.config/kcgroupsrc`

```
[Foreground Booster]
autostart=true
boostedCpuWeight=10000
```

## NVIDIA notes

- Works only with the **open** kernel modules: `dmem` regions are exported by
  the open module (driver >= 615.71.09). Closed/proprietary modules expose no
  `nvidia/.../vidmem` region, and the booster would have nothing to write.
- Check before anything else:
  `cat /sys/fs/cgroup/dmem.capacity` must list an `nvidia/.../vidmem` line.
- Reports on forums/CachyOS of the booster being flaky on laptop dGPUs (615.x)
  do not reproduce here on 620.85.02; if you hit it, the standard check is
  `cat /sys/fs/cgroup/$(cut -d: -f3 /proc/<pid>/cgroup)/dmem.*` while the game
  runs — empty/zero `current` means the driver is not accounting.
- A boosted `dmem.low` does **not** increase available VRAM; it only changes
  eviction order. An app that genuinely needs more than the GPU has will still
  spill or stutter.

## Caveats

- Only apps launched in their own systemd scope (`app-*.scope`) can be boosted.
  Apps started by KDE/Plasma 6 normally are; a process launched from a shell
  lands in that shell's scope instead.
- `dmem.capacity` is read once at startup: if the booster starts before the GPU
  driver registers its region, restart it.
- Existing `dmem.low` values are not cleaned on daemon exit and there is no
  startup sweep: a guard left on a background app keeps protecting it against
  the foreground until something rewrites it (protection, not a cap — but the
  wrong direction). `verify-foreground.sh` lists any such stale guard. While the
  daemon runs, the intermediate slice of an app that lost focus (or exited) is
  reset to 0 on the next focus change, so stale guards stay limited to the last
  focused app's own scope.
- Re-login (or `systemctl --user restart ...`) after installing so the unit is
  loaded from its final location.
- `patches/` is applied on every build; keep a patch's tree in sync with the
  tarball it targets, or `patch -p1` will fail loudly (`build-fedora.sh` runs
  under `set -e`).
