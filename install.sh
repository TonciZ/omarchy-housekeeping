#!/bin/bash
# Housekeeping installer. The user part needs no password: it links the checker into
# ~/.local/bin and starts its systemd user timers. The system part is optional and asks first.
set -euo pipefail

DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
BIN="$HOME/.local/bin"
UNITS="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"

command -v python3 >/dev/null || { echo "Housekeeping needs python3 (sudo pacman -S python)."; exit 1; }

echo "Installing the checks for $USER..."
mkdir -p "$BIN" "$UNITS"
ln -sfn "$DIR/bin/omarchy-housekeeping" "$BIN/omarchy-housekeeping"
install -m644 "$DIR"/systemd/user/omarchy-housekeeping-* "$UNITS/"
systemctl --user daemon-reload

# The checks start last, so they see the system part's own units as already there, not as new.
# From a trap, so they also start when the window is closed or Ctrl+C is pressed at the optional question.
finish() {
  trap - EXIT HUP INT TERM
  set +e
  systemctl --user enable --now omarchy-housekeeping-quick.timer omarchy-housekeeping-hourly.timer \
    omarchy-housekeeping-daily.timer omarchy-housekeeping-report.path
  systemctl --user start --no-block omarchy-housekeeping-quick.service omarchy-housekeeping-hourly.service \
    omarchy-housekeeping-daily.service
  echo "Done. The first results appear in the widget within a minute or two."
}
trap finish EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

echo
cat <<'TEXT'
Optional system part (needs sudo). It adds:
  - programs in /usr/bin that no package installed, and big leftover folders in /var/lib
  - a startup-change check of the sudo rules, and firewall (ufw) ports unused for 30 days
It installs /usr/local/bin/omarchy-housekeeping-root and a timer that runs it every 6 hours.
Its results are readable by the wheel group only. It never deletes anything.
TEXT
read -r -p "Install the system part now? [y/N] " answer || answer=""
if [[ "${answer,,}" == y* ]]; then
  if sudo install -m755 "$DIR/system/omarchy-housekeeping-root" /usr/local/bin/omarchy-housekeeping-root &&
     sudo install -m644 "$DIR"/systemd/system/omarchy-housekeeping-* /etc/systemd/system/ &&
     sudo systemctl daemon-reload && sudo systemctl enable --now omarchy-housekeeping-usage.timer; then
    sudo systemctl start omarchy-housekeeping-usage.service || true
    echo "System part installed. Remove it any time with: bash \"$DIR/uninstall.sh\""
  else
    echo "System part not installed. Run this installer again to retry."
  fi
else
  echo "Skipped. Run this installer again any time to add it."
fi
echo
