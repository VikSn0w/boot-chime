#!/bin/zsh
# Copies Homebrew's qemu-system-ppc and qemu-img, every non-system library they
# load, and the firmware the G4 needs into build/qemu, laid out as
# bin/, lib/ and share/qemu/ so QEMU finds its data relative to itself.
# Library references are rewritten to @loader_path and everything is re-signed.
# make-app.sh copies the result into the app bundle.
# Also bundles QEMU with the Screamer sound chip for Mac OS 9 (built by
# build-qemu-screamer.sh) as bin/qemu-system-ppc-screamer, with its own
# firmware in share/qemu-screamer.
set -euo pipefail

ROOT=${0:A:h:h}
OUT="$ROOT/build/qemu"
BREW=${BREW_PREFIX:-/opt/homebrew}
FIRMWARE=(openbios-ppc qemu_vga.ndrv vgabios.bin vgabios-stdvga.bin keymaps)

[[ -x $BREW/bin/qemu-system-ppc ]] || { echo "Homebrew QEMU not found in $BREW" >&2; exit 1; }

rm -rf "$OUT"
mkdir -p "$OUT/bin" "$OUT/lib" "$OUT/share/qemu"
for tool in qemu-system-ppc qemu-img; do
  cp "$(readlink -f "$BREW/bin/$tool")" "$OUT/bin/$tool"
done
for item in $FIRMWARE; do
  cp -R "$(readlink -f "$BREW/share/qemu")/$item" "$OUT/share/qemu/"
done
SCREAMER="$HOME/Library/Caches/PPCStudio/qemu-screamer/install"
[[ -x $SCREAMER/bin/qemu-system-ppc ]] || "$ROOT/scripts/build-qemu-screamer.sh"
cp "$SCREAMER/bin/qemu-system-ppc" "$OUT/bin/qemu-system-ppc-screamer"
mkdir -p "$OUT/share/qemu-screamer"
for item in $FIRMWARE; do
  cp -R "$SCREAMER/share/qemu/$item" "$OUT/share/qemu-screamer/"
done

# Homebrew paths each binary or library links against.
brew_deps() { otool -L "$1" | tail -n +2 | awk '{print $1}' | grep "^$BREW/" || true; }

# Copy the transitive closure of libraries.
queue=("$OUT"/bin/*)
while (( ${#queue} )); do
  file=$queue[1]; queue=("${(@)queue[2,-1]}")
  for dep in $(brew_deps "$file"); do
    name=${dep:t}
    [[ -f $OUT/lib/$name ]] && continue
    cp "$(readlink -f "$dep")" "$OUT/lib/$name"
    chmod u+w "$OUT/lib/$name"
    queue+=("$OUT/lib/$name")
  done
done

# Point every reference at the bundled copy.
for file in "$OUT"/bin/* "$OUT"/lib/*.dylib; do
  chmod u+w "$file"
  prefix=@loader_path/../lib
  if [[ $file == */lib/* ]]; then
    prefix=@loader_path
    install_name_tool -id "@loader_path/${file:t}" "$file" 2>/dev/null
  fi
  for dep in $(brew_deps "$file"); do
    install_name_tool -change "$dep" "$prefix/${dep:t}" "$file" 2>/dev/null
  done
  codesign --force --sign - "$file" 2>/dev/null
done

leftover=$(for f in "$OUT"/bin/* "$OUT"/lib/*.dylib; do brew_deps "$f"; done)
[[ -z $leftover ]] || { echo "unbundled references remain:\n$leftover" >&2; exit 1; }
echo "$OUT: $(ls "$OUT/lib" | wc -l | tr -d ' ') libraries, $(du -sh "$OUT" | cut -f1)"
