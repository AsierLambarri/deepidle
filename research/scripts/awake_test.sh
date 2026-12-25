#!/bin/bash
# Awake idle tests, screen on and screen off. Run: sudo bash awake_test.sh [status]
# 7 phases x 30 s, user hands-off. Temporary only: SSD LTR ignore (idx 41), Ethernet remove/rescan, screen DPMS off/on.
# Everything is restored on exit, Ctrl-C or error. No sleep, Wi-Fi never touched.
OUT=~/powershock/logs/20261223_claude_readonly/tests/awake_on_off.txt
DBG=/sys/kernel/debug/pmc_core; ETH=0000:2c:00.0; RP=0000:00:1c.0; BUS=/sys/class/pci_bus/0000:2c; LTR_IDX=41
U=user; UENV="XDG_RUNTIME_DIR=/run/user/1001 WAYLAND_DISPLAY=wayland-1 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1001/bus"
ts() { date +%H:%M:%S; }
st() { local d=/sys/bus/pci/devices/$1; [ -e $d ] || { echo "  $1 absent"; return; }; echo "  $1 $(cat $d/power_state) drv=$(basename "$(readlink $d/driver 2>/dev/null)")"; }
ltr() { grep -E "^$LTR_IDX\s" $DBG/ltr_show | awk '{print "  LTR " $2, $5, "ignore=" $NF}'; }
screen() { sudo -u $U env $UENV kscreen-doctor --dpms $1 >/dev/null 2>&1; echo "  screen: $(sudo -u $U env $UENV kscreen-doctor --dpms show 2>/dev/null | tr '\n' ' ')"; }
batw() { local n=0 s=0; for i in $(seq 14); do c=$(cat /sys/class/power_supply/BAT0/current_now); v=$(cat /sys/class/power_supply/BAT0/voltage_now)
  s=$((s + c/1000 * v/1000)); n=$((n+1)); sleep 2; done; echo "  battery (whole laptop): $(( s / n / 1000000 )).$(( (s / n % 1000000) / 100000 )) W avg"; }
sample() { echo "[$(ts)] --- $1 (30 s)"; local p0; p0=$(grep -o 'Package C10 : [0-9]*' $DBG/package_cstate_show | awk '{print $NF}')
  batw > /tmp/awk_bat.txt & local bp=$!
  turbostat --quiet --Summary --show Busy%,Bzy_MHz,IRQ,Pkg%pc2,Pkg%pc6,Pkg%pc8,Pk%pc10,SYS%LPI,PkgWatt,CorWatt,GFXWatt --interval 30 --num_iterations 1 2>&1 | sed 's/^/  /'
  wait $bp; cat /tmp/awk_bat.txt
  echo "  debugfs PC10 delta: $(( $(grep -o 'Package C10 : [0-9]*' $DBG/package_cstate_show | awk '{print $NF}') - p0 )) us"; }
eth_off() { echo "[$(ts)] Ethernet off"; ETH_CHANGED=1; echo 1 > /sys/bus/pci/devices/$ETH/remove
  for i in $(seq 20); do [ "$(cat /sys/bus/pci/devices/$RP/power_state)" = D3cold ] && break; sleep 0.5; done; st $RP; }
eth_on() { echo "[$(ts)] Ethernet on"; echo on > /sys/bus/pci/devices/$RP/power/control
  for i in $(seq 20); do [ "$(cat /sys/bus/pci/devices/$RP/power_state)" = D0 ] && break; sleep 0.25; done; sleep 1
  for i in $(seq 5); do echo 1 > $BUS/rescan; sleep 1; [ -e /sys/bus/pci/devices/$ETH ] && break; done
  for i in $(seq 20); do [ -e /sys/bus/pci/devices/$ETH/driver ] && break; sleep 0.5; done
  echo auto > /sys/bus/pci/devices/$RP/power/control; st $ETH
  [ -e /sys/bus/pci/devices/$ETH/driver ] && ETH_CHANGED=0 || echo "  !!! Ethernet did not come back (reboot fixes it)"; }
ltr_on()  { echo "[$(ts)] SSD LTR ignore"; LTR_CHANGED=1; echo $LTR_IDX > $DBG/ltr_ignore; ltr; }
ltr_off() { echo "[$(ts)] SSD LTR restore"; echo $LTR_IDX > $DBG/ltr_restore; LTR_CHANGED=0; ltr; }
restore() { trap '' INT TERM HUP; echo "[$(ts)] === RESTORE"
  [ "$SCREEN_CHANGED" = 1 ] && { screen on; SCREEN_CHANGED=0; }
  [ "$LTR_CHANGED" = 1 ] && ltr_off
  [ "$ETH_CHANGED" = 1 ] && eth_on; }
if [ "$1" = status ]; then st $RP; st $ETH; ltr; echo "  screen: $(sudo -u $U env $UENV kscreen-doctor --dpms show 2>&1 | tr '\n' ' ')"; echo "  AC online=$(cat /sys/class/power_supply/AC*/online 2>/dev/null)"; exit; fi
exec > >(trap '' INT TERM HUP; exec tee "$OUT") 2>&1; trap '' PIPE
echo "[$(ts)] Awake tests ($(grep -o 'BOOT_IMAGE=[^ ]*' /proc/cmdline), SSDT16 rev $(python3 -I -c "d=open('/sys/firmware/acpi/tables/SSDT16','rb').read();print(hex(int.from_bytes(d[24:28],'little')))"), AC=$(cat /sys/class/power_supply/AC*/online 2>/dev/null)). Hands off. Starting in 15 s."
st $RP; st $ETH; ltr
[ -e /sys/bus/pci/devices/$ETH/driver ] && [ "$(cat /sys/bus/pci/devices/$RP/power/control)" = auto ] || { echo "unexpected Ethernet state, aborting"; exit 1; }
grep -qE "^$LTR_IDX\s+PMC1:SOUTHPORT_E" $DBG/ltr_show || { echo "LTR index check failed, aborting"; exit 1; }
trap restore EXIT; trap 'exit 1' INT TERM HUP
sleep 15
sample "1 screen ON,  normal"
ltr_on;   sample "2 screen ON,  SSD request ignored"
eth_off;  sample "3 screen ON,  SSD ignored + Ethernet off"
echo "[$(ts)] screen off"; SCREEN_CHANGED=1; screen off
          sample "4 screen OFF, SSD ignored + Ethernet off"
eth_on;   sample "5 screen OFF, SSD ignored"
ltr_off;  sample "6 screen OFF, normal"
echo "[$(ts)] screen on"; screen on; SCREEN_CHANGED=0
          sample "7 screen ON,  normal (repeat of 1)"
trap - EXIT
echo "[$(ts)] === FINAL STATE"; st $RP; st $ETH; ltr; ip -br link show wlp0s20f3
echo "[$(ts)] DONE"
