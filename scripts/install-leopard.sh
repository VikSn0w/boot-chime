#!/bin/zsh
# One-time install: boots the Leopard DVD on an emulated G4 (QEMU mac99)
# with the empty base disk attached. Swap in the Xcode image afterwards with
# CDROM=vm/xcode312.iso and BOOT=c.
set -euo pipefail

ROOT=${0:A:h:h}
VM="$ROOT/vm"
# QEMU's sockets live off the project folder: the project may sit on an
# exFAT drive, which can't hold Unix sockets. Boot Chime uses the same folder.
RUN=/tmp/ppcstudio
mkdir -p "$RUN"
DISK=${DISK:-$VM/leopard-base.qcow2}
CDROM=${CDROM:-$VM/leopard-install.iso}
BOOT=${BOOT:-d}            # d = CD, c = hard disk
RAM=${RAM:-2048}           # mac99 maximum
RES=${RES:-1024x768x32}

[[ -f $DISK ]] || qemu-img create -f qcow2 "$DISK" 40G
[[ -f $CDROM ]] || { echo "missing $CDROM" >&2; exit 1; }

exec qemu-system-ppc \
  -M mac99,via=pmu \
  -cpu g4 \
  -m "$RAM" \
  -g "$RES" \
  -prom-env 'auto-boot?=true' \
  -prom-env 'vga-ndrv?=true' \
  -prom-env 'boot-args=-v' \
  -boot "$BOOT" \
  -drive file="$DISK",format=qcow2,media=disk,if=ide,index=0 \
  -drive file="$CDROM",format=raw,media=cdrom,if=ide,index=2 \
  -netdev user,id=net0 -device sungem,netdev=net0 \
  -monitor unix:"$RUN/monitor.sock",server,nowait \
  -display cocoa \
  -name "Boot Chime - Leopard install"
