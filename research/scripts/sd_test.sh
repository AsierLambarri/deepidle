#!/bin/bash
# SD card reader cost test, awake, terminal minimised, hands-off. Run: sudo bash sd_test.sh [status]
# Main fixes held on throughout (SSD LTR ignored + Ethernet off) so smaller effects become visible.
# Change tested: SD reader 2d:00.0 removed from the system (like the Ethernet test), its port 00:1c.5 allowed to power down, then rescanned back.
# Also counts wake-up sources per round (touchpad, Wi-Fi, GPU, timers). Everything restored at the end.
OUT=~/powershock/logs/20261223_claude_readonly/tests/sd_test.txt
DBG=/sys/kernel/debug/pmc_core; ETH=0000:2c:00.0; RP=0000:00:1c.0; BUS=/sys/class/pci_bus/0000:2c; LTR_IDX=41
SD=0000:2d:00.0; SDRP=0000:00:1c.5
U=user; UENV="XDG_RUNTIME_DIR=/run/user/1001 WAYLAND_DISPLAY=wayland-1 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1001/bus"
ts() { date +%H:%M:%S; }
st() { local d=/sys/bus/pci/devices/$1; [ -e $d ] || { echo "  $1 absent"; return; }; echo "  $1 $(cat $d/power_state) rt=$(cat $d/power/runtime_status) ctl=$(cat $d/power/control) drv=$(basename "$(readlink $d/driver 2>/dev/null)")"; }
screen() { sudo -u $U env $UENV kscreen-doctor --dpms $1 >/dev/null 2>&1; }
irqsnap() { awk 'NR>1{s=0; for(i=2;i<=NF;i++){ if($i ~ /^[0-9]+$/) s+=$i; else break }; k=$1; sub(":","",k); print k, s}' /proc/interrupts; }
batw() { local n=0 s=0; for i in $(seq 14); do c=$(cat /sys/class/power_supply/BAT0/current_now); v=$(cat /sys/class/power_supply/BAT0/voltage_now)
  s=$((s + c/1000 * v/1000)); n=$((n+1)); sleep 2; done; echo "  battery (whole laptop): $(( s / n / 1000000 )).$(( (s / n % 1000000) / 100000 )) W avg"; }
sample() { echo "[$(ts)] --- $1 (30 s)"; st $SD; st $SDRP; grep -E '^1\s' $DBG/ltr_show | awk '{print "  SD-port LTR " $5}'
  irqsnap > /tmp/ex_irq0; batw > /tmp/ex_bat.txt & local bp=$!
  turbostat --quiet --Summary --show Busy%,IRQ,Pkg%pc2,Pkg%pc6,Pkg%pc8,Pk%pc10,PkgWatt,CorWatt --interval 30 --num_iterations 1 2>&1 | sed 's/^/  /'
  wait $bp; cat /tmp/ex_bat.txt; irqsnap > /tmp/ex_irq1
  echo "  wakeups/s: $(join /tmp/ex_irq0 /tmp/ex_irq1 2>/dev/null | awk '{d=($3-$2)/30; if (d>=0.5) printf "%s=%.1f ", $1, d}')"
  echo "    (LOC=timer ticks, 35/146=touchpad, 178=GPU, 180/190=Wi-Fi, IWI/CAL/TLB=kernel internal)"; }
eth_off() { echo "[$(ts)] Ethernet off"; ETH_CHANGED=1; echo 1 > /sys/bus/pci/devices/$ETH/remove
  for i in $(seq 20); do [ "$(cat /sys/bus/pci/devices/$RP/power_state)" = D3cold ] && break; sleep 0.5; done; }
eth_on() { echo "[$(ts)] Ethernet on"; echo on > /sys/bus/pci/devices/$RP/power/control
  for i in $(seq 20); do [ "$(cat /sys/bus/pci/devices/$RP/power_state)" = D0 ] && break; sleep 0.25; done; sleep 1
  for i in $(seq 5); do echo 1 > $BUS/rescan; sleep 1; [ -e /sys/bus/pci/devices/$ETH ] && break; done
  for i in $(seq 20); do [ -e /sys/bus/pci/devices/$ETH/driver ] && break; sleep 0.5; done
  echo auto > /sys/bus/pci/devices/$RP/power/control; st $ETH
  [ -e /sys/bus/pci/devices/$ETH/driver ] && ETH_CHANGED=0 || echo "  !!! Ethernet did not come back (reboot fixes it)"; }
sd_remove() { echo "[$(ts)] SD reader REMOVED"; SD_CHANGED=1; echo 1 > /sys/bus/pci/devices/$SD/remove; echo auto > /sys/bus/pci/devices/$SDRP/power/control; sleep 3; st $SDRP; }
sd_on() { echo "[$(ts)] SD reader back"; echo on > /sys/bus/pci/devices/$SDRP/power/control
  for i in $(seq 20); do [ "$(cat /sys/bus/pci/devices/$SDRP/power_state)" = D0 ] && break; sleep 0.25; done; sleep 1
  for i in $(seq 5); do echo 1 > /sys/class/pci_bus/0000:2d/rescan; sleep 1; [ -e /sys/bus/pci/devices/$SD ] && break; done
  for i in $(seq 20); do [ -e /sys/bus/pci/devices/$SD/driver ] && break; sleep 0.5; done
  [ -e /sys/bus/pci/devices/$SD/power/control ] && echo on > /sys/bus/pci/devices/$SD/power/control
  st $SDRP; st $SD; [ -e /sys/bus/pci/devices/$SD/driver ] && SD_CHANGED=0 || echo "  !!! SD reader did not come back (reboot fixes it)"; }
restore() { trap '' INT TERM HUP; echo "[$(ts)] === RESTORE"
  [ "$SCREEN_CHANGED" = 1 ] && { screen on; SCREEN_CHANGED=0; }
  [ "$SD_CHANGED" = 1 ] && sd_on
  [ "$LTR_CHANGED" = 1 ] && { echo $LTR_IDX > $DBG/ltr_restore; LTR_CHANGED=0; }
  [ "$ETH_CHANGED" = 1 ] && eth_on; }
if [ "$1" = status ]; then st $SD; st $SDRP; st $RP; st $ETH; grep -E "^($LTR_IDX|1)\s" $DBG/ltr_show | awk '{print "  LTR " $2, $5, "ignore=" $NF}'; exit; fi
exec > >(trap '' INT TERM HUP; exec tee "$OUT") 2>&1; trap '' PIPE
echo "[$(ts)] SD reader test (SSDT16 rev $(python3 -I -c "d=open('/sys/firmware/acpi/tables/SSDT16','rb').read();print(hex(int.from_bytes(d[24:28],'little')))"), AC=$(cat /sys/class/power_supply/AC*/online 2>/dev/null)). Hands off."
[ "$(cat /sys/bus/pci/devices/$SD/power/control)" = on ] && [ "$(cat /sys/bus/pci/devices/$SDRP/power/control)" = on ] || { echo "SD reader not in expected state, aborting"; exit 1; }
[ -e /sys/bus/pci/devices/$ETH/driver ] && grep -qE "^$LTR_IDX\s+PMC1:SOUTHPORT_E" $DBG/ltr_show || { echo "unexpected state, aborting"; exit 1; }
trap restore EXIT; trap 'exit 1' INT TERM HUP
echo "[$(ts)] main fixes on: SSD LTR ignore + Ethernet off"; LTR_CHANGED=1; echo $LTR_IDX > $DBG/ltr_ignore; eth_off
sleep 10
sample "1 screen ON,  main fixes"
sd_remove; sample "2 screen ON,  main fixes + SD reader removed"
echo "[$(ts)] screen off"; SCREEN_CHANGED=1; screen off
          sample "3 screen OFF, main fixes + SD reader removed"
sd_on;    sample "4 screen OFF, main fixes"
echo "[$(ts)] screen on"; screen on; SCREEN_CHANGED=0
          sample "5 screen ON,  main fixes (repeat of 1)"
restore; trap - EXIT
echo "[$(ts)] === FINAL STATE"; st $SD; st $SDRP; st $RP; st $ETH; grep -E "^$LTR_IDX\s" $DBG/ltr_show | awk '{print "  LTR " $2, "ignore=" $NF}'; ip -br link show wlp0s20f3
echo "[$(ts)] DONE"
