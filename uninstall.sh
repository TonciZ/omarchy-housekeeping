#!/bin/bash
# Removes what install.sh added. Your findings and settings stay unless you pass --purge.
set -uo pipefail

UNITS="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy-housekeeping"
CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/omarchy-housekeeping"

systemctl --user disable --now omarchy-housekeeping-quick.timer omarchy-housekeeping-hourly.timer \
  omarchy-housekeeping-daily.timer omarchy-housekeeping-report.path 2>/dev/null
rm -f "$UNITS"/omarchy-housekeeping-* "$HOME/.local/bin/omarchy-housekeeping"
systemctl --user daemon-reload
echo "Removed the user part."

if [[ -e /usr/local/bin/omarchy-housekeeping-root || -e /etc/systemd/system/omarchy-housekeeping-usage.timer ]]; then
  echo "Removing the system part (needs sudo)..."
  sudo systemctl disable --now omarchy-housekeeping-usage.timer omarchy-housekeeping-accounting.service 2>/dev/null
  # Switch process accounting off only if Housekeeping switched it on, and no other
  # accounting service (the acct package) runs it now.
  if sudo test -e /var/lib/omarchy-housekeeping/accounting-owner \
      && ! systemctl is-active --quiet psacct.service && ! systemctl is-active --quiet acct.service; then
    sudo python3 -c 'import ctypes; ctypes.CDLL("libc.so.6").acct(None)'
  else
    echo "Process accounting was not switched on by Housekeeping, so it is left as it is."
  fi
  sudo rm -f /usr/local/bin/omarchy-housekeeping-root /etc/systemd/system/omarchy-housekeeping-*
  sudo rm -rf /var/lib/omarchy-housekeeping
  sudo systemctl daemon-reload
  echo "Removed the system part. The accounting log is kept: delete it with"
  echo "  sudo rm -rf /var/log/omarchy-housekeeping"
fi

if [[ "${1:-}" == "--purge" ]]; then
  rm -rf "$STATE" "$CONFIG"
  echo "Deleted your findings and settings."
else
  echo "Your findings and settings are kept in $STATE and $CONFIG (run with --purge to delete them)."
fi
