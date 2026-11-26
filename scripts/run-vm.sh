#!/bin/zsh
# Everyday launcher: boots Leopard + Xcode from the writable overlay
# (vm/current.qcow2 on top of the read-only vm/base-leopard-xcode.qcow2),
# or from the standalone image named in vm/disk-location (see vm-disk.sh).
# SSH into the guest with: ssh -F vm/ssh/config ppc-vm
#   HEADLESS=1   run without a window
#   EMBED=1      no QEMU window; screen served on /tmp/ppcstudio/vnc.sock for Boot Chime
#   CDROM=path   attach a disc image
#   FRESH=1      boot normally even if a suspended session is saved (discards it)
#   MACHINE=os9  boot Mac OS 9 instead (MacOS9.qcow2), with Screamer sound
#                through QEMU built by build-qemu-screamer.sh; no SSH
# If Boot Chime suspended the VM, it resumes from that snapshot instead of
# booting; run scripts/guest-ready.sh once SSH answers to consume it.
set -euo pipefail

ROOT=${0:A:h:h}
VM="$ROOT/vm"
# QEMU's sockets live off the project folder: the project may sit on an
# exFAT drive, which can't hold Unix sockets. Boot Chime uses the same folder.
RUN=/tmp/ppcstudio
mkdir -p "$RUN"
MACHINE=${MACHINE:-leopard}
RES=${RES:-1920x1080x32}  # must be a qemu_vga.ndrv mode; Boot Chime picks one for the screen
SSH_PORT=${SSH_PORT:-2222}
SUSPEND=ppcstudio-suspend

source "$ROOT/scripts/qemu-path.sh"
source "$ROOT/scripts/vm-disk.sh"
if [[ $MACHINE == os9 ]]; then
  RAM=${RAM:-1024}        # OS 9 can't use more than 1.5 GB
  MARKER="$VM/suspended-os9"
  QEMU=qemu-system-ppc-screamer
  # Its firmware sits next to it in the app bundle, or in the build folder.
  qemu_bin=$(whence -p $QEMU || true)
  if [[ -z $qemu_bin ]]; then
    QEMU="$HOME/Library/Caches/PPCStudio/qemu-screamer/install/bin/qemu-system-ppc"
    FIRMWARE="${QEMU:h:h}/share/qemu"
  else
    FIRMWARE="${qemu_bin:h:h}/share/qemu-screamer"
  fi
  [[ -x $(whence -p $QEMU) ]] || { echo "QEMU with Screamer isn't built: run scripts/build-qemu-screamer.sh" >&2; exit 1; }
  # USB keyboard and mouse (via=pmu), like Leopard: with QEMU's ADB mouse
  # (plain mac99) the pointer jumps to the screen corners once OS 9's
  # desktop is up. Screamer's sound goes to the Mac's current output. Its
  # buffer is 128 frames (patches/screamer-os9-sound.patch) and refills once
  # per audio-timer tick, so the timer runs every 2 ms (default 10) to keep
  # up with 44.1 kHz.
  machine=(-M mac99,via=pmu -L "$FIRMWARE" -audiodev coreaudio,id=snd0,timer-period=2000 -global screamer.audiodev=snd0)
  netdev=(-netdev user,id=net0)
  NAME="Boot Chime (Mac OS 9)"
else
  RAM=${RAM:-2048}        # mac99 maximum
  MARKER="$VM/suspended"
  QEMU=qemu-system-ppc
  [[ -f $DISK ]] || "$ROOT/scripts/reset-vm.sh"
  machine=(-M mac99,via=pmu)
  netdev=(-netdev user,id=net0,hostfwd=tcp:127.0.0.1:$SSH_PORT-:22)
  NAME="Boot Chime"
fi

# A second QEMU would fail on the disk lock, but only after replacing the
# running VM's monitor and VNC sockets with dead ones.
if pgrep -qf "qemu-system-ppc.*Boot Chime"; then
  echo "the VM is already running" >&2
  exit 1
fi

# A suspend snapshot is resumable once: after suspending, Boot Chime writes
# vm/suspended (vm/suspended-os9 for OS 9) holding the disk's modification time, and resuming consumes the
# marker before QEMU starts. Without the marker (already resumed, or FRESH=1),
# or if the disk changed since (e.g. the SSD was used on the iPad), loading the
# snapshot would roll the disk back, so it's deleted instead.
resume=()
if qemu-img snapshot -l -U "$DISK" | grep -qw "$SUSPEND"; then
  if [[ -f $MARKER && -z ${FRESH:-} && $(<"$MARKER") == $(stat -f %m "$DISK") ]]; then
    resume=(-loadvm "$SUSPEND")
  else
    qemu-img snapshot -d "$SUSPEND" "$DISK"
  fi
fi
rm -f "$MARKER"

cdrom=()
[[ -n ${CDROM:-} ]] && cdrom=(-drive file="$CDROM",format=raw,media=cdrom,if=ide,index=2)

display=(-display cocoa,zoom-to-fit=on)
[[ -n ${HEADLESS:-} ]] && display=(-display none)
[[ -n ${EMBED:-} ]] && display=(-display none -vnc unix:"$RUN/vnc.sock")

exec $QEMU \
  "${machine[@]}" \
  -cpu g4 \
  -m "$RAM" \
  -g "$RES" \
  -prom-env 'auto-boot?=true' \
  -prom-env 'vga-ndrv?=true' \
  -boot c \
  -drive file="$DISK",format=qcow2,media=disk,if=ide,index=0 \
  "${cdrom[@]}" \
  "${resume[@]}" \
  "${netdev[@]}" \
  -device sungem,netdev=net0 \
  -monitor unix:"$RUN/monitor.sock",server,nowait \
  "${display[@]}" \
  -name "$NAME"
