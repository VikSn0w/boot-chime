#!/bin/zsh
# Prepares Mini vMac 37.03 (https://www.gryphel.com/c/minivmac/), configured
# as a Macintosh 128K, for PPC Studio: downloads the source into
# ~/Library/Caches/PPCStudio/minivmac, runs Mini vMac's own setup tool, and
# gathers the emulator core, its generated configuration and PPC Studio's
# glue (OSGLUPPC.c, PPCVMac.h) into vmac/core. The Mac app (Package.swift)
# and the iPad app (iPad/project.yml) compile vmac/core directly.
set -euo pipefail

VMAC=${0:A:h}
CORE="$VMAC/core"
VERSION=37.03
BASE="$HOME/Library/Caches/PPCStudio/minivmac"
TARBALL="$BASE/minivmac-$VERSION.src.tgz"
WORK="$BASE/work"

mkdir -p "$BASE"
[[ -f $TARBALL ]] || curl -fsSL -o "$TARBALL" \
  "https://www.gryphel.com/d/minivmac/minivmac-$VERSION/minivmac-$VERSION.src.tgz"

rm -rf "$WORK" && mkdir -p "$WORK"
tar -xzf "$TARBALL" -C "$WORK" --strip-components 1
cd "$WORK"
cc -w setup/tool.c -o setup_t
# The SDL variant is the closest to what OSGLUPPC.c does; its SDL bits are
# switched off below.
./setup_t -t mc64 -m 128K -api sd2 -sound 1 > setup.sh
set +u; . ./setup.sh; set -u  # its script uses unset variables

# Point the configuration at OSGLUPPC.c instead of SDL.
sed -i '' -e 's|^#include <SDL2/SDL.h>||' -e 's|#define WantOSGLUSDL 1|#define WantOSGLUPPC 1|' cfg/CNFUIOSG.h
# PPC Studio has its own controls and window: no Control-key menu, no full
# screen or magnify modes; run at the real 128K's speed (sound needs 1x).
sed -i '' -E \
  -e 's/^#define UseControlKeys 1/#define UseControlKeys 0/' \
  -e 's/^#define WantEnblCtrl(Int|Rst|Ktg) 1/#define WantEnblCtrl\1 0/' \
  -e 's/^#define VarFullScreen 1/#define VarFullScreen 0/' \
  -e 's/^#define MayFullScreen 1/#define MayFullScreen 0/' \
  -e 's/^#define EnableMagnify 1/#define EnableMagnify 0/' \
  -e 's/^#define WantInitSpeedValue [0-9]+/#define WantInitSpeedValue 0/' \
  cfg/CNFUDOSG.h

# Keep Disk Copy 4.2 images (most 1984 disk images) writable: by default
# Mini vMac write-protects them, so MacPaint can't make its scratch file and
# nothing can be saved. With tag support it updates their tags and checksums.
sed -i '' -e 's/^#define Sony_SupportTags 0/#define Sony_SupportTags 1/' \
  -e 's/^#define Sony_WantChecksumsUpdated 0/#define Sony_WantChecksumsUpdated 1/' cfg/CNFUDPIC.h

# The core's sources, as the generated Xcode project lists them.
sources=($(grep -o '[A-Z0-9][A-Z0-9]*\.c' minivmac.xcodeproj/project.pbxproj | sort -u | grep -v OSGLUSDL.c))

rm -rf "$CORE" && mkdir -p "$CORE"
cp src/*.h cfg/*.h "$CORE/"
for f in $sources; do cp "src/$f" "$CORE/"; done
cp "$VMAC/OSGLUPPC.c" "$CORE/"
# SwiftPM wants a C target's public header in include/.
mkdir -p "$CORE/include" && cp "$VMAC/PPCVMac.h" "$CORE/include/" && cp "$VMAC/PPCVMac.h" "$CORE/"
find "$CORE" -name '._*' -delete
echo "vmac/core: ${#sources} core files + OSGLUPPC.c"
