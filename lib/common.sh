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
    | grep -vE '^(0-rescue|deepidle|powershock|acpitest)' | grep -v '~debug' | sort -V | tail -1) || true
  [ -n "$newest" ] && command -v grub2-set-default >/dev/null && grub2-set-default "$MID-$newest"
  echo "${newest:-none}"
}

ppd_is_ours() { grep -qE 'deepidle|powershock|ps-powersave' /etc/tuned/ppd.conf 2>/dev/null; }

# The first, hand-made install used "powershock" names. Remove it (keeping its tuned profiles until
# the caller has switched tuned away from them: legacy_cleanup_profiles).
legacy_files() {
  echo /usr/local/sbin/powershock-boot /usr/local/sbin/powershock-ethernet /etc/systemd/system/powershock-boot.service \
    /etc/systemd/system/powershock-ethernet-auto.service /etc/systemd/system/powershock-ethernet-on.service \
    /etc/systemd/system/powershock-ethernet-off.service /etc/systemd/system/powershock-sleep.service \
    /etc/udev/rules.d/90-powershock-charger.rules /etc/polkit-1/rules.d/50-powershock-ethernet.rules \
    /etc/kernel/install.d/95-powershock-entry.install "/boot/loader/entries/$MID-powershock.conf" \
    /boot/powershock-ssdt16-v3.cpio /etc/NetworkManager/conf.d/90-powershock-wifi-powersave.conf
}
legacy_present() { local f; for f in $(legacy_files); do [ -e "$f" ] && return 0; done; [ -d "$(tuned_dir)/ps-powersave" ]; }
legacy_cleanup() {
  [ -z "$R" ] && legacy_present || return 0
  say "removing the first install (powershock names)"
  systemctl disable powershock-boot.service powershock-ethernet-auto.service powershock-sleep.service >/dev/null 2>&1 || true
  [ -d /run/powershock ] && mkdir -p /run/deepidle && cp -n /run/powershock/ac-last /run/deepidle/ 2>/dev/null
  rm -f $(legacy_files); rm -rf /run/powershock
  local h; h=$(user_home) || true
  if [ -n "$h" ]; then
    rm -f "$h/.local/share/applications/powershock-ethernet-on.desktop" "$h/.config/autostart/powershock-check.desktop"
    if grep -qs 'powershock-ethernet' "$h/ethernet-switch.sh"; then   # keep the user's habit: ~/ethernet-switch.sh -> new command
      if [ -x /usr/local/bin/deepidle-ethernet-switch ]; then ln -sfn /usr/local/bin/deepidle-ethernet-switch "$h/ethernet-switch.sh"
      else rm -f "$h/ethernet-switch.sh"; fi
    fi
  fi
}
legacy_cleanup_profiles() { [ -z "$R" ] && rm -rf "$(tuned_dir)/ps-powersave" "$(tuned_dir)/ps-balanced" "$(tuned_dir)/ps-performance"; true; }
