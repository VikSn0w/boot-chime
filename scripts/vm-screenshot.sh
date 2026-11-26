#!/bin/zsh
# Saves the VM screen as a PNG via the QEMU monitor socket.
set -euo pipefail

ROOT=${0:A:h:h}
# QEMU's sockets live off the project folder: the project may sit on an
# exFAT drive, which can't hold Unix sockets. Boot Chime uses the same folder.
RUN=/tmp/ppcstudio
mkdir -p "$RUN"
OUT=${1:-$ROOT/vm/screen.png}
PPM=$ROOT/vm/screen.ppm

rm -f "$PPM"
python3 -I - "$RUN/monitor.sock" "$PPM" <<'EOF'
import socket, sys, time
s = socket.socket(socket.AF_UNIX)
s.connect(sys.argv[1])
s.sendall(f"screendump {sys.argv[2]}\n".encode())
time.sleep(1)
s.close()
EOF
sips -s format png "$PPM" --out "$OUT" >/dev/null
echo "$OUT"
