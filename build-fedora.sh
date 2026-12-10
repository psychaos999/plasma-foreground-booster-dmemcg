#!/usr/bin/env bash
# Build KCGroups (dmemcg fork) + Plasma foreground booster on Fedora.
#
#   ./build-fedora.sh            # build + install into ~/.local (no root)
#   ./build-fedora.sh --system   # build + install into /usr (root)
#
# Verified on Fedora 46 (Rawhide), kernel 7.4.0-0.rc6.fc46, plasma-workspace 6.8.80,
# Qt 6.12.1, KF 6.34.0, NVIDIA open kernel module 620.85.02.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD="$HERE/build"

KCG_TAR="$HERE/sources/kcgroups-dmemcg-experimental-0.2.tar.gz"
BOOSTER_TAR="$HERE/sources/booster-dmemcg-experimental-0.2.tar.gz"

MODE=user
for arg in "$@"; do
    case "$arg" in
        --system) MODE=system ;;
        -h|--help) sed -n '2,9p' "$0"; exit 0 ;;
        *) echo "unknown option: $arg" >&2; exit 2 ;;
    esac
done

if [[ $MODE == system ]]; then
    PREFIX=/usr
else
    PREFIX="$HOME/.local"
fi

PKGS=(
    cmake gcc gcc-c++ extra-cmake-modules patch
    qt6-qtbase-devel
    kf6-kconfig-devel kf6-kdbusaddons-devel kf6-kwindowsystem-devel
    plasma-workspace-devel
)

missing=()
for p in "${PKGS[@]}"; do
    rpm -q "$p" >/dev/null 2>&1 || missing+=("$p")
done
if ((${#missing[@]})); then
    echo "Missing build dependencies:" >&2
    printf '  %s\n' "${missing[@]}" >&2
    echo "Install with: sudo dnf install ${missing[*]}" >&2
    exit 3
fi

for t in "$KCG_TAR" "$BOOSTER_TAR"; do
    [[ -f "$t" ]] || { echo "missing source: $t" >&2; exit 4; }
done
( cd "$HERE/sources" && sha256sum -c SHA256SUMS >/dev/null )

# ---- unpack ----
rm -rf "$BUILD/src"
mkdir -p "$BUILD/src"
tar xzf "$KCG_TAR" -C "$BUILD/src"
tar xzf "$BOOSTER_TAR" -C "$BUILD/src"

KCG_SRC="$BUILD/src/kcgroups-kcgroups-dmemcg-experimental-0.2"
BOOSTER_SRC="$BUILD/src/kcgroups-booster-dmemcg-experimental-0.2"

# ---- local patches (the pinned tarballs stay upstream-identical) ----
# patches/kcgroups/*.patch  -> applied at the kcgroups tree root
# patches/booster/*.patch   -> applied at the booster tree root
apply_patches() {
    local src="$1" dir="$2" p
    [[ -d "$dir" ]] || return 0
    for p in "$dir"/*.patch; do
        [[ -e "$p" ]] || continue
        echo "applying $(basename "$p") to $(basename "$src")"
        patch -p1 -d "$src" -i "$p"
    done
}
apply_patches "$KCG_SRC" "$HERE/patches/kcgroups"
apply_patches "$BOOSTER_SRC" "$HERE/patches/booster"

# Autostart dir is absolute (/etc/xdg/autostart) in KDEInstallDirs; keep a
# user-local install purely inside the prefix.
AUTOSTART_DIR="$PREFIX/share/autostart"

# ---- KCGroups (KF5CGroups library, dmemcg fork) ----
# NOTE: -DBUILD_WITH_QT6=ON is required. The fork's CMakeLists defaults
# QT_MAJOR_VERSION to 5 and will otherwise look for Qt5DBus.
cmake -S "$KCG_SRC" -B "$BUILD/kcgroups" \
      -DCMAKE_INSTALL_PREFIX="$PREFIX" \
      -DCMAKE_BUILD_TYPE=RelWithDebInfo \
      -DBUILD_WITH_QT6=ON \
      -DBUILD_TESTING=OFF
cmake --build "$BUILD/kcgroups" -j"$(nproc)"

if [[ $MODE == system ]]; then
    sudo cmake --install "$BUILD/kcgroups" --prefix "$PREFIX"
else
    cmake --install "$BUILD/kcgroups" --prefix "$PREFIX"
fi

# ---- Plasma foreground booster ----
# LibTaskManager comes from plasma-workspace-devel; KF5CGroups from the prefix.
cmake -S "$BOOSTER_SRC" -B "$BUILD/booster" \
      -DCMAKE_INSTALL_PREFIX="$PREFIX" \
      -DCMAKE_BUILD_TYPE=RelWithDebInfo \
      -DCMAKE_PREFIX_PATH="$PREFIX" \
      -DKDE_INSTALL_AUTOSTARTDIR="$AUTOSTART_DIR" \
      -DBUILD_TESTING=OFF
cmake --build "$BUILD/booster" -j"$(nproc)"

if [[ $MODE == system ]]; then
    sudo cmake --install "$BUILD/booster" --prefix "$PREFIX"
else
    cmake --install "$BUILD/booster" --prefix "$PREFIX"
    # systemd only reads user units from ~/.config/systemd/user
    mkdir -p "$HOME/.config/systemd/user"
    cp "$PREFIX/lib/systemd/user/plasma-foreground-booster.service" \
       "$HOME/.config/systemd/user/"
    mkdir -p "$HOME/.config/autostart"
    cp "$AUTOSTART_DIR/org.kde.foreground-booster.desktop" "$HOME/.config/autostart/" 2>/dev/null || true
    systemctl --user daemon-reload
fi

echo
echo "Installed into $PREFIX"
ls -l "$PREFIX/bin/foreground_booster" "$PREFIX/lib64/libKF5CGroups.so.5.73.0" "$PREFIX/lib/systemd/user/plasma-foreground-booster.service" 2>/dev/null || true
echo
echo "Start it with:"
echo "  systemctl --user restart plasma-foreground-booster.service"
echo "  systemctl --user status  plasma-foreground-booster.service"
