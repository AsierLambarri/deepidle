#!/bin/bash
# deepidle uninstaller, root part. Started by ../uninstall.sh. Removes deepidle (and the first, "powershock"-named
# install), restores the previous power-mode settings and the normal default boot entry. Restart afterwards.
set -euo pipefail
SRC=${1:?source directory}; . "$SRC/lib/common.sh"
[ "$(id -u)" = 0 ] || die "run me through uninstall.sh (needs root)"
[ -z "$R" ] || die "staging is not supported by the uninstaller"
# Ethernet back on first (if it was switched off), while the scripts still exist
for s in /usr/local/sbin/deepidle-ethernet /usr/local/sbin/powershock-ethernet; do [ -x $s ] && { $s on || true; break; }; done
systemctl disable $DEEPIDLE_SERVICES >/dev/null 2>&1 || true
h=$(user_home) || true
[ -n "$h" ] && [ "$(readlink "$h/ethernet-switch.sh" 2>/dev/null)" = /usr/local/bin/deepidle-ethernet-switch ] && rm -f "$h/ethernet-switch.sh"
rm -f "${DEEPIDLE_FILES[@]/#//}"
legacy_cleanup
if ppd_is_ours; then
  if [ -r /etc/deepidle/ppd.conf.orig ]; then cp /etc/deepidle/ppd.conf.orig /etc/tuned/ppd.conf; else printf '%s\n' "$STOCK_PPD" > /etc/tuned/ppd.conf; fi
  say "power modes: back to the previous settings"
fi
T=$(tuned_dir); rm -rf "$T/deepidle-powersave" "$T/deepidle-balanced" "$T/deepidle-performance"
systemctl try-restart tuned.service tuned-ppd.service 2>/dev/null || true
legacy_cleanup_profiles
rm -rf /etc/deepidle /run/deepidle
systemctl daemon-reload; udevadm control --reload 2>/dev/null || true
say "default boot entry: $(default_to_stock)"
say "removed. Restart to be fully back to stock (the HPET and SSD settings reset at restart)."
