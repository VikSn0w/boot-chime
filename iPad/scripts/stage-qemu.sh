#!/bin/zsh
# Copies the iPadOS QEMU build (deps/build/sysroot-iOS-arm64, from
# build-qemu-ios.sh) into the app: the frameworks QEMU links against, plus
# the PowerPC Mac firmware. Xcode embeds and signs them.
set -euo pipefail
IPAD=${0:A:h:h}
# Optional argument: iOS (default, the iPad) or iOS_Simulator.
# QEMU_SYSROOT overrides where the build is (e.g. a build folder off the SSD).
SYSROOT="${QEMU_SYSROOT:-$IPAD/deps/build/sysroot-${1:-iOS}-arm64}"
[[ -d $SYSROOT/Frameworks/qemu-ppc-softmmu.framework ]] || { echo "build QEMU first: scripts/build-qemu-ios.sh" >&2; exit 1; }

# QEMU and everything it loads, found by following @rpath links.
typeset -A seen
queue=(qemu-ppc-softmmu)
while (( ${#queue} )); do
  name=${queue[1]}; shift queue
  [[ -n ${seen[$name]:-} ]] && continue
  seen[$name]=1
  for dep in $(otool -L "$SYSROOT/Frameworks/$name.framework/$name" | awk '/@rpath/ {print $1}' | sed 's|@rpath/||;s|\.framework/.*||'); do
    [[ $dep == $name ]] || queue+=($dep)
  done
done

rm -rf "$IPAD/Vendor/Frameworks"
mkdir -p "$IPAD/Vendor/Frameworks" "$IPAD/Resources/qemu"
for name in ${(k)seen}; do
  cp -R "$SYSROOT/Frameworks/$name.framework" "$IPAD/Vendor/Frameworks/"
done
for item in openbios-ppc qemu_vga.ndrv vgabios.bin vgabios-stdvga.bin keymaps; do cp -R "$SYSROOT/share/qemu/$item" "$IPAD/Resources/qemu/"; done
echo "staged: ${(k)seen}"
