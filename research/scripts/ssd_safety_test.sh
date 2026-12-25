#!/bin/bash
# SSD safety test for ignoring the NVMe 4 us LTR (PMC1:SOUTHPORT_E, index 41). Temporary: everything restored at the end, or by a reboot.
# Ethernet removed during the test (so the package can reach PC10 at all), restored at the end. Test files in /var/tmp, deleted.
# Usage: sudo bash ssd_safety_test.sh [idle]   (idle = screen off, bursty parts only, no 4 GB part)
# Rounds: A = LTR respected (stock), B = LTR ignored. Each: bursty random reads 45 s, bursty write+sync 30 s, 4 GB write/read with data check.
OUT=~/powershock/logs/20261223_claude_readonly/tests/ssd_safety_test.txt
HERE=~/powershock/logs/20261223_claude_readonly/scripts
DBG=/sys/kernel/debug/pmc_core; ETH=0000:2c:00.0; RP=0000:00:1c.0; BUS=/sys/class/pci_bus/0000:2c; LTR_IDX=41; TF=/var/tmp/powershock_ssdtest
exec > >(trap '' INT TERM HUP; exec tee -a "$OUT") 2>&1; trap '' PIPE
MODE=$1; U=user; UENV="XDG_RUNTIME_DIR=/run/user/1001 WAYLAND_DISPLAY=wayland-1 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1001/bus"
screen() { sudo -u $U env $UENV kscreen-doctor --dpms $1 >/dev/null 2>&1; }
ts() { date +%H:%M:%S; }; START=$(date '+%Y-%m-%d %H:%M:%S')
errs() { echo "  AER SSD 01:00.0 cor/nonfatal/fatal: $(for t in correctable nonfatal fatal; do tail -1 /sys/bus/pci/devices/0000:01:00.0/aer_dev_$t | awk '{printf $2"/"}'; done) | port 00:06.0: $(for t in correctable nonfatal fatal; do tail -1 /sys/bus/pci/devices/0000:00:06.0/aer_dev_$t 2>/dev/null | awk '{printf $2"/"}'; done)"
  echo "  SSD health: $(nvme smart-log /dev/nvme0 2>/dev/null | grep -E '^(critical_warning|media_errors|num_err_log_entries|temperature)' | sed 's/  */ /g' | tr '\n' ';')"; }
eth_off() { echo "[$(ts)] Ethernet off"; ETH_CHANGED=1; echo 1 > /sys/bus/pci/devices/$ETH/remove
  for i in $(seq 20); do [ "$(cat /sys/bus/pci/devices/$RP/power_state)" = D3cold ] && break; sleep 0.5; done; echo "  port 1c.0: $(cat /sys/bus/pci/devices/$RP/power_state)"; }
eth_on() { echo "[$(ts)] Ethernet on"; echo on > /sys/bus/pci/devices/$RP/power/control
  for i in $(seq 20); do [ "$(cat /sys/bus/pci/devices/$RP/power_state)" = D0 ] && break; sleep 0.25; done; sleep 1
  for i in $(seq 5); do echo 1 > $BUS/rescan; sleep 1; [ -e /sys/bus/pci/devices/$ETH ] && break; done
  for i in $(seq 20); do [ -e /sys/bus/pci/devices/$ETH/driver ] && break; sleep 0.5; done
  echo auto > /sys/bus/pci/devices/$RP/power/control
  [ -e /sys/bus/pci/devices/$ETH/driver ] && { ETH_CHANGED=0; echo "  Ethernet back, driver $(basename $(readlink /sys/bus/pci/devices/$ETH/driver))"; } || echo "  !!! Ethernet did not come back (reboot fixes it)"; }
ltr_restore() { grep -qE "^$LTR_IDX\s+PMC1:SOUTHPORT_E.*LTR_IGNORE: 1" $DBG/ltr_show && echo $LTR_IDX > $DBG/ltr_restore; }
restore() { trap '' INT TERM HUP; [ "$MODE" = idle ] && screen on; echo "[$(ts)] restore"; ltr_restore; [ "$ETH_CHANGED" = 1 ] && eth_on; rm -f $TF.*
  echo "  SSD LTR ignore=$(grep -E "^$LTR_IDX\s" $DBG/ltr_show | awk '{print $NF}')"; }
round() { echo "[$(ts)] --- round $1"
  turbostat --quiet --Summary --show Busy%,Pkg%pc2,Pkg%pc6,Pkg%pc8,Pk%pc10,PkgWatt --interval 76 --num_iterations 1 > $TF.ts 2>&1 &
  python3 -I $HERE/ssd_io.py randread /dev/nvme0n1 45 20
  python3 -I $HERE/ssd_io.py syncwrite $TF.sw 30 20
  wait; echo "  processor during the two bursty parts:"; sed 's/^/    /' $TF.ts
  [ "$MODE" = idle ] || python3 -I $HERE/ssd_io.py seqverify $TF.seq 4096; }
echo; echo "================ [$(ts)] SSD safety test ${MODE} (AC=$(cat /sys/class/power_supply/AC*/online), battery $(cat /sys/class/power_supply/BAT0/capacity)%)"
[ -e /sys/bus/pci/devices/$ETH/driver ] && grep -qE "^$LTR_IDX\s+PMC1:SOUTHPORT_E.*LTR_IGNORE: 0" $DBG/ltr_show || { echo "unexpected state, aborting"; exit 1; }
trap restore EXIT; trap 'exit 1' INT TERM HUP
echo "[$(ts)] errors before:"; errs
eth_off; [ "$MODE" = idle ] && { screen off; echo "[$(ts)] screen off"; sleep 5; } || sleep 3
round "A: SSD request respected (stock)"
echo $LTR_IDX > $DBG/ltr_ignore; echo "[$(ts)] SSD request IGNORED"; sleep 3
round "B: SSD request ignored (the fix)"
ltr_restore; echo "[$(ts)] SSD request respected again"
echo "[$(ts)] errors after:"; errs
echo "  kernel messages about disk/PCIe since start:"; journalctl -k --since "$START" --no-pager -o short | cut -c8- | grep -iE 'nvme|AER|i/o error|blk_update|timeout|csum|btrfs.*(error|warn)|pcieport' | tail -10 | sed 's/^/    /'
echo "  (none listed above = clean)"
