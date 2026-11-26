#!/bin/zsh
# Builds Boot Chime for the iPad and packs it as "Boot Chime.ipa" for SideStore,
# next to Leopard.qcow2 (or at the path given as the first argument).
# SideStore re-signs it with your Apple ID, so the signing team here doesn't matter.
set -euo pipefail
IPAD=${0:A:h:h}
OUT=${1:-$IPAD:h/Boot Chime.ipa}
WORK=$(mktemp -d)   # off the SSD: exFAT's ._ files would break code signing
trap 'rm -rf $WORK' EXIT

cd $IPAD
[[ -f Signing.yml ]] || cp Signing.example.yml Signing.yml   # SideStore re-signs anyway
xcodegen generate -q
xcodebuild -project PPCStudioPad.xcodeproj -scheme PPCStudio -configuration Debug \
  -destination 'generic/platform=iOS' -derivedDataPath $WORK/dd -allowProvisioningUpdates \
  CURRENT_PROJECT_VERSION=$(date +%Y%m%d.%H%M) \
  -quiet build
mkdir -p $WORK/Payload
ditto "$WORK/dd/Build/Products/Debug-iphoneos/Boot Chime.app" "$WORK/Payload/Boot Chime.app"
(cd $WORK && COPYFILE_DISABLE=1 zip -qry -X app.ipa Payload)
cp $WORK/app.ipa "$OUT"
echo "made: $OUT"
