# Shared by the deepidle installer and uninstaller (sourced, run as root).
R=${DEEPIDLE_ROOT:-}                     # staging root: write files under it and run no system commands (tests)
REPO_URL=${DEEPIDLE_REPO_URL:-https://github.com/AsierLambarri/deepidle}
CONF=$R/etc/deepidle/deepidle.conf
MID=$(cat /etc/machine-id)
say() { printf 'deepidle: %s\n' "$*"; }
die() { say "$*"; exit 1; }
run() { if [ -n "$R" ]; then echo "  (staging, skipped) $*"; else "$@"; fi; }
tuned_dir() { if [ -d /etc/tuned/profiles ]; then echo /etc/tuned/profiles; else echo /etc/tuned; fi; }
user_home() { [ -n "${DEEPIDLE_USER:-}" ] && [ "$DEEPIDLE_USER" != root ] && getent passwd "$DEEPIDLE_USER" | cut -d: -f6; }

# Every file deepidle may install (relative to /). The uninstaller removes exactly these.
DEEPIDLE_FILES=(
  usr/local/sbin/deepidle-boot usr/local/sbin/deepidle-ethernet usr/local/bin/deepidle-ethernet-switch
  etc/systemd/system/deepidle-boot.service etc/systemd/system/deepidle-sleep.service
  etc/systemd/system/deepidle-ethernet-auto.service etc/systemd/system/deepidle-ethernet-on.service
  etc/systemd/system/deepidle-ethernet-off.service
  etc/udev/rules.d/90-deepidle-charger.rules etc/polkit-1/rules.d/50-deepidle-ethernet.rules
  usr/local/share/applications/deepidle-ethernet-on.desktop etc/xdg/autostart/deepidle-check.desktop
  etc/kernel/install.d/99-deepidle-entry.install "boot/loader/entries/$MID-deepidle.conf" boot/deepidle-acpi.cpio
  etc/NetworkManager/conf.d/90-deepidle-wifi-powersave.conf
)
DEEPIDLE_SERVICES="deepidle-boot.service deepidle-ethernet-auto.service deepidle-sleep.service"

# Fedora's tuned-ppd default, restored if no backup of the user's own file exists.
STOCK_PPD='[main]
# The default PPD profile
default=balanced
battery_detection=true
sysfs_acpi_monitor=true

[profiles]
# PPD = TuneD
power-saver=powersave
balanced=balanced
performance=throughput-performance

[battery]
# PPD = TuneD
balanced=balanced-battery'

default_to_stock() {   # make the newest normal entry the default; prints its name
  local newest
  newest=$(for f in /boot/loader/entries/"$MID"-*.conf; do [ -e "$f" ] && f=${f##*/"$MID"-} && echo "${f%.conf}"; done \
    | grep -vE '^(0-rescue|deepidle)' | grep -v '~debug' | sort -V | tail -1) || true
  [ -n "$newest" ] && command -v grub2-set-default >/dev/null && grub2-set-default "$MID-$newest"
  echo "${newest:-none}"
}

ppd_is_ours() { grep -q deepidle /etc/tuned/ppd.conf 2>/dev/null; }

