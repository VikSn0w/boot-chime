#!/bin/zsh
# Run once Leopard answers SSH after the VM starts (Boot Chime and ppcbuild
# both do), or for Mac OS 9 (MACHINE=os9) once its screen is up:
# - drops the suspend snapshot if the VM resumed from it, freeing its space
#   (run-vm.sh already refuses to resume it twice)
# - sets the guest clock, which stood still while suspended. Needs the
#   one-time sudo rule from scripts/allow-clock-sync.sh; skipped otherwise.
set -uo pipefail

ROOT=${0:A:h:h}
VM="$ROOT/vm"
# QEMU's sockets live off the project folder: the project may sit on an
# exFAT drive, which can't hold Unix sockets. Boot Chime uses the same folder.
RUN=/tmp/ppcstudio
mkdir -p "$RUN"
SSH=(ssh -F "$VM/ssh/config" -o BatchMode=yes ppc-vm)

zmodload zsh/net/socket zsh/system
# Reads monitor output until the "(qemu) " prompt, or gives up after 10s.
until_prompt() {
  local buf= chunk
  for _ in {1..100}; do
    sysread -t 0.1 -i $1 chunk && buf+=$chunk
    [[ $buf == *'(qemu) ' ]] && return 0
  done
  return 1
}
if zsocket "$RUN/monitor.sock" 2>/dev/null; then
  fd=$REPLY
  until_prompt $fd && { print -u $fd "delvm ppcstudio-suspend"; until_prompt $fd; }
  exec {fd}>&-
fi

# Mac OS 9 has no SSH; it reads the date from the emulated clock at boot.
[[ ${MACHINE:-leopard} == os9 ]] && exit 0

# Leopard's date takes mmddHHMMccyy.ss.
"${SSH[@]}" "sudo /bin/date -u $(date -u +%m%d%H%M%Y.%S) </dev/null >/dev/null 2>&1" 2>/dev/null \
  || echo "guest clock not synced (run scripts/allow-clock-sync.sh once)" >&2
exit 0
