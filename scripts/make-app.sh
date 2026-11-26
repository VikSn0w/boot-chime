#!/bin/zsh
# Builds the Swift package and wraps it as ~/Applications/Boot Chime.app
# (or $APP_DIR/Boot Chime.app). The app is kept off the project folder, which
# may be on an exFAT drive whose "._" files break code signing.
# The app finds the VM images and scripts through PPCProjectRoot in Info.plist.
set -euo pipefail

ROOT=${0:A:h:h}
APP="${APP_DIR:-$HOME/Applications}/Boot Chime.app"

swift build -c release --package-path "$ROOT"
BIN=$(swift build -c release --package-path "$ROOT" --show-bin-path)/PPCStudio

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
ditto --norsrc --noextattr "$BIN" "$APP/Contents/MacOS/PPCStudio"
[[ -f "$ROOT/App/Resources/AppIcon.icns" ]] || swift "$ROOT/scripts/make-icon.swift"
ditto --norsrc --noextattr "$ROOT/App/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
[[ -x "$ROOT/build/qemu/bin/qemu-system-ppc" ]] || "$ROOT/scripts/bundle-qemu.sh"
ditto --norsrc --noextattr "$ROOT/build/qemu" "$APP/Contents/Resources/qemu"
find "$APP" -name '._*' -delete

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Boot Chime</string>
  <key>CFBundleDisplayName</key><string>Boot Chime</string>
  <key>CFBundleIdentifier</key><string>local.ppcstudio</string>
  <key>CFBundleExecutable</key><string>PPCStudio</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>PPCProjectRoot</key><string>$ROOT</string>
</dict>
</plist>
EOF

codesign --force --sign - "$APP"
echo "$APP"
