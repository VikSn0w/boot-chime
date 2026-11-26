# Sourced by the VM scripts: sets DISK to the disk image in use.
# Leopard (MACHINE unset or "leopard"): vm/current.qcow2 by default (an
# overlay on the read-only base image). vm/disk-location can name a
# standalone image elsewhere instead, e.g. on an external SSD shared with the
# iPad; then the drive must be connected.
# Mac OS 9 (MACHINE=os9): MacOS9.qcow2 in the project folder, or the image
# named in vm/os9-disk-location.
_vm="${0:A:h:h}/vm"
if [[ ${MACHINE:-leopard} == os9 ]]; then
  DISK="${0:A:h:h}/MacOS9.qcow2"
  [[ -f $_vm/os9-disk-location ]] && DISK=$(<"$_vm/os9-disk-location")
  if [[ ! -f $DISK ]]; then
    echo "Mac OS 9's disk isn't available: $DISK" >&2
    exit 1
  fi
elif [[ -f $_vm/disk-location ]]; then
  DISK=$(<"$_vm/disk-location")
  if [[ ! -f $DISK ]]; then
    echo "Leopard's disk isn't available: $DISK (is the drive connected?)" >&2
    exit 1
  fi
else
  DISK="$_vm/current.qcow2"
fi
unset _vm
