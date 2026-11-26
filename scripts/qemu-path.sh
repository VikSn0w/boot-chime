# Sourced by the VM scripts: prefer the QEMU bundled in Boot Chime.app, so
# Homebrew is only needed to build the app, not to run the VM.
_bundled="${APP_DIR:-$HOME/Applications}/Boot Chime.app/Contents/Resources/qemu/bin"
[[ -x $_bundled/qemu-system-ppc ]] && PATH="$_bundled:$PATH"
PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
unset _bundled
