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

if [[ -e /usr/local/bin/omarchy-housekeeping-root || -e /etc/systemd/system/omarchy-housekeeping-usage.timer \
      || -e /etc/systemd/system/omarchy-housekeeping-accounting.service ]]; then
  echo "Removing the system part (needs sudo)..."
  sudo systemctl disable --now omarchy-housekeeping-usage.timer 2>/dev/null
  sudo systemctl disable --now omarchy-housekeeping-accounting.service 2>/dev/null  # left by versions before 1.0.2
  if sudo rm -f /usr/local/bin/omarchy-housekeeping-root /etc/systemd/system/omarchy-housekeeping-* &&
     sudo rm -rf /var/lib/omarchy-housekeeping; then
    sudo systemctl daemon-reload
    echo "Removed the system part."
  else
    echo "The system part is still installed: run this again to remove it." >&2
  fi
fi

if [[ "${1:-}" == "--purge" ]]; then
  rm -rf "$STATE" "$CONFIG"
  echo "Deleted your findings and settings."
else
  echo "Your findings and settings are kept in $STATE and $CONFIG (run with --purge to delete them)."
fi
