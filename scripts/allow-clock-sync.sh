#!/bin/zsh
# One-time setup: lets Boot Chime set Leopard's clock after resuming from
# suspend, by allowing the VM user to run /bin/date as root without a
# password. Asks for the Leopard account password once.
set -euo pipefail

VM=${0:A:h:h}/vm
ssh -F "$VM/ssh/config" -t ppc-vm \
  'rule="$USER ALL=(root) NOPASSWD: /bin/date"; sudo sh -c "grep -qF \"$rule\" /etc/sudoers || echo \"$rule\" >> /etc/sudoers" && echo "clock sync allowed"'
