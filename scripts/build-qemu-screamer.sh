#!/bin/zsh
# Builds QEMU with the Screamer sound chip (Mark Cave-Ayland's screamer branch),
# which Mac OS 9 needs for sound; Homebrew's QEMU doesn't have it.
# Source and build live on the Mac's own disk (the project may be on exFAT),
# in ~/Library/Caches/PPCStudio. bundle-qemu.sh then bundles the result as
# qemu-system-ppc-screamer next to Homebrew's qemu-system-ppc.
set -euo pipefail

BRANCH=${SCREAMER_BRANCH:-screamer-v10.2.0}
BASE="$HOME/Library/Caches/PPCStudio/qemu-screamer"
SRC="$BASE/src"
PREFIX="$BASE/install"

mkdir -p "$BASE"
if [[ ! -d $SRC/.git ]]; then
  git clone --depth 1 --branch "$BRANCH" https://github.com/mcayland/qemu.git "$SRC"
fi

# Boot Chime's fixes for Mac OS 9 sound (scrappy, late sound; see the patch).
PATCH="${0:A:h:h}/patches/screamer-os9-sound.patch"
if git -C "$SRC" apply --check "$PATCH" 2>/dev/null; then
  git -C "$SRC" apply "$PATCH"
fi

export PATH="/opt/homebrew/bin:$PATH"
mkdir -p "$SRC/build"
cd "$SRC/build"
../configure --prefix="$PREFIX" --target-list=ppc-softmmu \
  --enable-coreaudio --enable-cocoa --enable-slirp \
  --disable-docs --disable-werror --disable-gtk --disable-sdl
make -j"$(sysctl -n hw.ncpu)"
make install
# Screamer is part of mac-io, not a -device, so check the build's device list.
grep -q "CONFIG_SCREAMER" "$SRC/build/ppc-softmmu-config-devices.h" || {
  echo "the build has no screamer device" >&2; exit 1; }
echo "$PREFIX/bin/qemu-system-ppc"
