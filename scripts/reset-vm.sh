#!/bin/zsh
# Discards all changes since the clean Leopard + Xcode install by recreating
# the overlay disk. The base image is never modified.
set -euo pipefail

VM=${0:A:h:h}/vm
source "${0:A:h}/qemu-path.sh"

source "${0:A:h}/vm-disk.sh"

if pgrep -qf "qemu-system-ppc.*Boot Chime"; then
  echo "VM is running; shut it down first" >&2
  exit 1
fi
if [[ $DISK == "$VM/current.qcow2" ]]; then
  rm -f "$DISK"
  qemu-img create -q -f qcow2 -b base-leopard-xcode.qcow2 -F qcow2 "$DISK"
else
  # A standalone image (e.g. on the SSD shared with the iPad) gets a fresh
  # full copy of the clean install, so it keeps working without the base.
  qemu-img convert -O qcow2 "$VM/base-leopard-xcode.qcow2" "$DISK.resetting"
  mv "$DISK.resetting" "$DISK"
fi
rm -f "$VM/suspended"
echo "reset $DISK"
