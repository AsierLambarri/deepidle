#!/bin/bash
# deepidle installer, root part. Started by ../install.sh; usage: install-root.sh SOURCE_DIR
# Detects which fixes apply to this machine, shows the plan, installs them. Re-running it updates an install.
set -euo pipefail
SRC=${1:?source directory}; . "$SRC/lib/common.sh"
[ "$(id -u)" = 0 ] || die "run me through install.sh (needs root)"
[ "$(uname -m)" = x86_64 ] && command -v systemctl >/dev/null && command -v python3 >/dev/null \
  || die "needs an x86_64 Linux with systemd and python3"
DRY=${DEEPIDLE_DRY_RUN:-}; ONLY=${DEEPIDLE_ONLY:-}; SKIP=${DEEPIDLE_SKIP:-}
ALL="table hpet ssd-ltr ethernet modes wifi"
BOOT_FEATURES="table hpet ssd-ltr ethernet"     # these act only from the "· power fixes" boot entry

# Hardware where a fix was tested. Add a line only after testing (see README, "Adding hardware").
TABLE_BOARD=Executive-14-UC2; TABLE_BIOS=N.1.17GOS11
TABLE_SHA=ba86cd7eac6737ffdc59a8b4c07a04e27d2546950d6e8c80d0db25dd806260f1
KNOWN_SSD_LTR=("KINGSTON SNV3S500G|PMC1:SOUTHPORT_E")

declare -A WHY; SSD_MODEL=""; SSD_LTR=""; ETH=""; ETH_PORT=""
dmi() { cat "/sys/class/dmi/id/$1" 2>/dev/null || true; }
no_lockdown() { [ ! -r /sys/kernel/security/lockdown ] || grep -q '\[none\]' /sys/kernel/security/lockdown; }
bls_grub() { compgen -G "/boot/loader/entries/$MID-*.conf" >/dev/null && compgen -G "/boot/vmlinuz-*" >/dev/null && command -v kernel-install >/dev/null; }
intel() { grep -qm1 GenuineIntel /proc/cpuinfo; }

detect_table() {
  [ "$(dmi board_name)" = "$TABLE_BOARD" ] || { WHY[table]="only for the Slimbook $TABLE_BOARD"; return 1; }
  [ "$(dmi bios_version)" = "$TABLE_BIOS" ] || { WHY[table]="made for BIOS $TABLE_BIOS, this one is $(dmi bios_version)"; return 1; }
  python3 -I "$SRC/acpi/slimbook-executive-14-uc2/make-ssdt16-v3.py" --check || { WHY[table]="the ACPI table is not the expected one"; return 1; }
  no_lockdown || { WHY[table]="Secure Boot lockdown is on (the kernel refuses table fixes)"; return 1; }
}
detect_hpet() {
  intel || { WHY[hpet]="Intel only"; return 1; }
  [ -r /sys/firmware/acpi/tables/HPET ] || { WHY[hpet]="no HPET"; return 1; }
  local cs=/sys/devices/system/clocksource/clocksource0
  if grep -qw hpet $cs/available_clocksource || grep -qi hpet /proc/timer_list; then WHY[hpet]="Linux uses the HPET here"; return 1; fi
  no_lockdown || { WHY[hpet]="Secure Boot lockdown is on (no hardware register access)"; return 1; }
}
detect_ssd_ltr() {
  no_lockdown || { WHY[ssd-ltr]="Secure Boot lockdown is on (no power-controller access)"; return 1; }
  local ltr=/sys/kernel/debug/pmc_core/ltr_show n m k
  [ -r $ltr ] || { WHY[ssd-ltr]="no Intel power-controller debug interface"; return 1; }
  for n in /sys/class/nvme/nvme*; do
    m=$(xargs < "$n/model" 2>/dev/null) || continue
    for k in "${KNOWN_SSD_LTR[@]}"; do
      if [ "$m" = "${k%%|*}" ] && awk -v n="${k##*|}" '$2==n {f=1} END {exit !f}' $ltr; then SSD_MODEL=$m; SSD_LTR=${k##*|}; return 0; fi
    done
  done
  WHY[ssd-ltr]="SSD/platform pair not tested (tested: ${KNOWN_SSD_LTR[*]%%|*})"; return 1
}
detect_ethernet() {
  local d
  for d in /sys/bus/pci/devices/*; do
    if [ "$(cat "$d/vendor") $(cat "$d/device")" = "0x1f0a 0x6801" ]; then
      ETH=${d##*/}; ETH_PORT=$(basename "$(dirname "$(readlink -f "$d")")"); return 0
    fi
  done
  # chip absent: it may be switched off right now (on battery) by an earlier install
  if [ -r /etc/deepidle/deepidle.conf ] && grep -q '^ETH=' /etc/deepidle/deepidle.conf; then
    ETH=$(sed -n 's/^ETH=//p' /etc/deepidle/deepidle.conf); ETH_PORT=$(sed -n 's/^ETH_PORT=//p' /etc/deepidle/deepidle.conf); return 0
  elif [ -r /usr/local/sbin/powershock-ethernet ]; then
    ETH=$(sed -n 's/^ETH=\([0-9a-f:.]*\);.*/\1/p' /usr/local/sbin/powershock-ethernet); ETH_PORT=$(sed -n 's/.* RP=\([0-9a-f:.]*\);.*/\1/p' /usr/local/sbin/powershock-ethernet)
    [ -n "$ETH" ] && [ -n "$ETH_PORT" ] && return 0
  fi
  WHY[ethernet]="no Motorcomm YT6801 Ethernet chip"; return 1
}
detect_modes() {
  command -v tuned-adm >/dev/null && systemctl cat tuned-ppd.service >/dev/null 2>&1 || { WHY[modes]="needs tuned + tuned-ppd (Fedora's default)"; return 1; }
  [ -w /sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference ] && intel || { WHY[modes]="needs an Intel CPU with intel_pstate (HWP)"; return 1; }
}
detect_wifi() {
  systemctl is-active -q NetworkManager || { WHY[wifi]="needs NetworkManager"; return 1; }
  local n
  for n in /sys/class/net/*; do [ -d "$n/wireless" ] && [ "$(basename "$(readlink -f "$n/device/driver")")" = iwlwifi ] && return 0; done
  WHY[wifi]="measured only on Intel Wi-Fi (iwlwifi)"; return 1
}

# ---- plan ----
FEATURES=""
for f in $ALL; do
  if [ -n "$ONLY" ] && [[ " $ONLY " != *" $f "* ]]; then WHY[$f]="not in DEEPIDLE_ONLY"; continue; fi
  if [[ " $SKIP " == *" $f "* ]]; then WHY[$f]="in DEEPIDLE_SKIP"; continue; fi
  if [[ " $BOOT_FEATURES " == *" $f "* ]] && ! bls_grub; then WHY[$f]="needs a GRUB + BLS boot setup (Fedora-style)"; continue; fi
  "detect_${f//-/_}" && FEATURES="$FEATURES $f"
done
FEATURES=${FEATURES# }
declare -A DESC=([table]="corrected SSD-slot ACPI table (sleep: SSD powers off)" [hpet]="stop the unused HPET counter at boot (sleep: S0ix)"
  [ssd-ltr]="ignore the SSD's 4 µs wake-up request (awake idle: package C10)" [ethernet]="Ethernet chip on only with the charger (idle + sleep)"
  [modes]="tuned power modes: Power saver / Balanced / Performance" [wifi]="Wi-Fi power saving off (no saving measured, lower latency)")
say "plan for this machine ($(dmi sys_vendor) $(dmi product_name), $(. /etc/os-release; echo "$PRETTY_NAME")):"
for f in $ALL; do
  if [[ " $FEATURES " == *" $f "* ]]; then printf '  [x] %-9s %s\n' "$f" "${DESC[$f]}"; else printf '  [ ] %-9s skipped: %s\n' "$f" "${WHY[$f]}"; fi
done
[ -z "$DRY" ] || { say "dry run: nothing changed"; exit 0; }
[ -n "$FEATURES" ] || { say "nothing to install on this machine"; exit 0; }
has() { [[ " $FEATURES " == *" $1 "* ]]; }
any_boot() { local f; for f in $BOOT_FEATURES; do has $f && return 0; done; return 1; }

# ---- install ----
SYSTEMCTL=$( [ -x /usr/bin/systemctl ] && echo /usr/bin/systemctl || command -v systemctl)
inst() {   # inst SRC_REL DEST MODE: copy from payload/, filling in the project URL and paths
  mkdir -p "$(dirname "$R/$2")"
  sed -e "s|@REPO_URL@|$REPO_URL|g" -e "s|@SYSTEMCTL@|$SYSTEMCTL|g" "$SRC/payload/$1" > "$R/$2.tmp"
  chmod "$3" "$R/$2.tmp"; mv "$R/$2.tmp" "$R/$2"
}
for f in "${DEEPIDLE_FILES[@]}"; do           # start clean (re-install / update): deepidle's own files, except the boot
  case "$f" in boot/*) ;; *) rm -f "${R:-}/$f" ;; esac   # entry and table, which are replaced in place below
done
mkdir -p "$R/etc/deepidle"
{
  echo "# Written by the deepidle installer on $(date +%F). Re-run the installer to change it; uninstall: $REPO_URL"
  echo "FEATURES=\"$FEATURES\""
  if has table; then echo "TABLE_BIOS=$TABLE_BIOS"; echo "TABLE_SHA=$TABLE_SHA"; echo "ACPI_CPIO=deepidle-acpi.cpio"; fi
  if has ssd-ltr; then echo "SSD_MODEL=\"$SSD_MODEL\""; echo "SSD_LTR=$SSD_LTR"; fi
  if has ethernet; then echo "ETH=$ETH"; echo "ETH_PORT=$ETH_PORT"; fi
  echo "TUNED_DIR=$(tuned_dir)"
} > "$CONF"
if has table || has hpet || has ssd-ltr; then
  inst sbin/deepidle-boot usr/local/sbin/deepidle-boot 755; inst systemd/deepidle-boot.service etc/systemd/system/deepidle-boot.service 644
fi
if has ethernet || has ssd-ltr; then inst systemd/deepidle-sleep.service etc/systemd/system/deepidle-sleep.service 644; fi
if has ethernet; then
  inst sbin/deepidle-ethernet usr/local/sbin/deepidle-ethernet 755; inst bin/deepidle-ethernet-switch usr/local/bin/deepidle-ethernet-switch 755
  for m in auto on off; do inst systemd/deepidle-ethernet-$m.service etc/systemd/system/deepidle-ethernet-$m.service 644; done
  inst udev/90-deepidle-charger.rules etc/udev/rules.d/90-deepidle-charger.rules 644
  inst polkit/50-deepidle-ethernet.rules etc/polkit-1/rules.d/50-deepidle-ethernet.rules 644
  inst applications/deepidle-ethernet-on.desktop usr/local/share/applications/deepidle-ethernet-on.desktop 644
fi
if has table; then
  mkdir -p "$R/boot"; python3 -I "$SRC/acpi/slimbook-executive-14-uc2/make-ssdt16-v3.py" "$R/boot/deepidle-acpi.cpio"
  inst autostart/deepidle-check.desktop etc/xdg/autostart/deepidle-check.desktop 644
fi
if any_boot; then
  inst kernel-install/99-deepidle-entry.install etc/kernel/install.d/99-deepidle-entry.install 755
  DEEPIDLE_ROOT=$R "$R/etc/kernel/install.d/99-deepidle-entry.install" add "$(uname -r)"
  [ -n "$R" ] || say "boot entry: $(sed -n 's/^title //p' "/boot/loader/entries/$MID-deepidle.conf") (default)"
fi
if has modes; then
  T=$(tuned_dir)
  for p in powersave balanced performance; do inst tuned/deepidle-$p/tuned.conf "${T#/}/deepidle-$p/tuned.conf" 644; done
  if [ ! -e /etc/deepidle/ppd.conf.orig ]; then
    if ppd_is_ours; then printf '%s\n' "$STOCK_PPD" > "$R/etc/deepidle/ppd.conf.orig"; else cp /etc/tuned/ppd.conf "$R/etc/deepidle/ppd.conf.orig"; fi
  fi
  inst tuned/ppd.conf etc/tuned/ppd.conf 644
fi
if has wifi; then
  inst NetworkManager/90-deepidle-wifi-powersave.conf etc/NetworkManager/conf.d/90-deepidle-wifi-powersave.conf 644
  if [ -z "$R" ] && command -v iw >/dev/null; then   # apply now without reconnecting
    for n in /sys/class/net/*; do [ -d "$n/wireless" ] && iw dev "${n##*/}" set power_save off 2>/dev/null || true; done
  fi
fi

has table || rm -f "$R/boot/deepidle-acpi.cpio"
if ! any_boot && [ -e "$R/boot/loader/entries/$MID-deepidle.conf" ]; then
  rm -f "$R/boot/loader/entries/$MID-deepidle.conf"; [ -n "$R" ] || say "default boot entry: $(default_to_stock)"
fi

# ---- activate (skipped in staging) ----
legacy_cleanup
run systemctl daemon-reload
for s in $DEEPIDLE_SERVICES; do [ -e "$R/etc/systemd/system/$s" ] && run systemctl enable -q "$s"; done
run udevadm control --reload
if has modes; then
  run systemctl try-restart tuned.service tuned-ppd.service; legacy_cleanup_profiles
  [ -n "$R" ] || { sleep 3; say "power mode now: $(tuned-adm active 2>/dev/null | sed 's/.*: //')"; }
fi
if [ -z "$R" ] && { has hpet || has ssd-ltr || has table; }; then systemctl start deepidle-boot.service || true; fi   # no-op outside the power-fixes entry

say "installed: $FEATURES"
any_boot && say "the boot-time fixes act from the next restart, in the '· power fixes' entry (now the default)."
say "state: deepidle-boot status; deepidle-ethernet status | undo: curl -fsSL $REPO_URL/raw/main/uninstall.sh | bash"
