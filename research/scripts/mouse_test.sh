#!/bin/bash
# Logitech receiver autosuspend test. Temporary; a reboot or replugging the receiver also undoes it.
#   sudo bash mouse_test.sh measure : fixes on (SSD LTR ignore + Ethernet off); 30 s screen off with the receiver as is (always on);
#                                     receiver -> autosuspend allowed; 30 s screen off; screen on; fixes off.
#                                     LEAVES the receiver in autosuspend + a resume-time trace running, for the user's feel test.
#   sudo bash mouse_test.sh restore : receiver back to always-on; report how often it slept/woke and how long each wake took.
#   sudo bash mouse_test.sh status  : read-only
OUT=~/powershock/logs/20261223_claude_readonly/tests/mouse_test.txt
DBG=/sys/kernel/debug/pmc_core; ETH=0000:2c:00.0; RP=0000:00:1c.0; BUS=/sys/class/pci_bus/0000:2c; LTR_IDX=41; TR=/sys/kernel/tracing
U=user; UENV="XDG_RUNTIME_DIR=/run/user/1001 WAYLAND_DISPLAY=wayland-1 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1001/bus"
R=$(grep -l c52b /sys/bus/usb/devices/*/idProduct 2>/dev/null | head -1 | xargs -r dirname); RN=${R##*/}
ts() { date +%H:%M:%S; }
screen() { sudo -u $U env $UENV kscreen-doctor --dpms $1 >/dev/null 2>&1; }
rst() { echo "  receiver $RN: ctl=$(cat $R/power/control) rt=$(cat $R/power/runtime_status) delay=$(cat $R/power/autosuspend_delay_ms)ms | hub 3-5 rt=$(cat /sys/bus/usb/devices/3-5/power/runtime_status) | xHCI 14.0 rt=$(cat /sys/bus/pci/devices/0000:00:14.0/power/runtime_status)"; }
measure() { echo "[$(ts)] --- $1 (30 s, screen off)"; rst
  local s0=$(cat $R/power/runtime_suspended_time) a0=$(cat $R/power/runtime_active_time)
  turbostat --quiet --Summary --show Busy%,Pkg%pc2,Pkg%pc6,Pkg%pc8,Pk%pc10,PkgWatt --interval 30 --num_iterations 1 2>&1 | sed 's/^/  /' &
  local tp=$! n=0 sum=0; for i in $(seq 14); do c=$(cat /sys/class/power_supply/BAT0/current_now); v=$(cat /sys/class/power_supply/BAT0/voltage_now); sum=$((sum + c/1000*v/1000)); n=$((n+1)); sleep 2; done; wait $tp
  [ "$(cat /sys/class/power_supply/AC*/online)" = 0 ] && echo "  laptop $(( sum/n/1000000 )).$(( (sum/n%1000000)/100000 )) W avg" || echo "  laptop W n/a (charger)"
  local s1=$(cat $R/power/runtime_suspended_time) a1=$(cat $R/power/runtime_active_time)
  echo "  receiver asleep $(( 100*(s1-s0)/((s1-s0)+(a1-a0)+1) ))% of the window"; rst; }
eth_off() { echo "[$(ts)] Ethernet off"; ETH_CHANGED=1; echo 1 > /sys/bus/pci/devices/$ETH/remove
  for i in $(seq 20); do [ "$(cat /sys/bus/pci/devices/$RP/power_state)" = D3cold ] && break; sleep 0.5; done; }
eth_on() { echo "[$(ts)] Ethernet on"; echo on > /sys/bus/pci/devices/$RP/power/control
  for i in $(seq 20); do [ "$(cat /sys/bus/pci/devices/$RP/power_state)" = D0 ] && break; sleep 0.25; done; sleep 1
  for i in $(seq 5); do echo 1 > $BUS/rescan; sleep 1; [ -e /sys/bus/pci/devices/$ETH ] && break; done
  for i in $(seq 20); do [ -e /sys/bus/pci/devices/$ETH/driver ] && break; sleep 0.5; done
  echo auto > /sys/bus/pci/devices/$RP/power/control
  [ -e /sys/bus/pci/devices/$ETH/driver ] && { ETH_CHANGED=0; echo "  Ethernet ok"; } || echo "  !!! Ethernet did not come back (reboot fixes it)"; }
fixes_off() { [ "$SCREEN_CHANGED" = 1 ] && { screen on; SCREEN_CHANGED=0; }
  [ "$LTR_CHANGED" = 1 ] && { echo $LTR_IDX > $DBG/ltr_restore; LTR_CHANGED=0; }; [ "$ETH_CHANGED" = 1 ] && eth_on; }
trace_on() { echo 0 > $TR/tracing_on; echo > $TR/trace; echo "name == \"$RN\"" > $TR/events/rpm/filter
  for e in rpm_suspend rpm_resume rpm_return_int; do echo 1 > $TR/events/rpm/$e/enable; done; echo 1 > $TR/tracing_on; }
trace_off() { echo 0 > $TR/tracing_on; for e in rpm_suspend rpm_resume rpm_return_int; do echo 0 > $TR/events/rpm/$e/enable; done; echo 0 > $TR/events/rpm/filter; }
[ -n "$R" ] || { echo "Logitech receiver not plugged in"; exit 1; }
case "$1" in
status) rst; exit ;;
measure)
  exec > >(trap '' INT TERM HUP; exec tee -a "$OUT") 2>&1; trap '' PIPE
  echo; echo "================ [$(ts)] receiver test: measure (AC=$(cat /sys/class/power_supply/AC*/online))"
  [ "$(cat $R/power/control)" = on ] && [ -e /sys/bus/pci/devices/$ETH/driver ] && grep -qE "^$LTR_IDX\s+PMC1:SOUTHPORT_E.*LTR_IGNORE: 0" $DBG/ltr_show || { echo "unexpected state, aborting"; exit 1; }
  trap 'fixes_off; echo on > $R/power/control; trace_off; echo "[$(ts)] aborted: all restored"' EXIT; trap 'exit 1' INT TERM HUP
  echo "[$(ts)] fixes ON"; LTR_CHANGED=1; echo $LTR_IDX > $DBG/ltr_ignore; eth_off; sleep 5
  SCREEN_CHANGED=1; screen off; sleep 2
  measure "A: receiver ALWAYS ON (Linux default)"
  echo "[$(ts)] receiver -> autosuspend allowed (sleeps after 2 s without input, wakes on movement)"; trace_on; echo auto > $R/power/control
  for i in $(seq 20); do [ "$(cat $R/power/runtime_status)" = suspended ] && break; sleep 0.5; done
  measure "B: receiver AUTOSUSPEND allowed"
  fixes_off; trap - EXIT
  echo "[$(ts)] screen on, fixes off. Receiver LEFT in autosuspend + resume trace running for the feel test."; rst ;;
restore)
  exec > >(trap '' INT TERM HUP; exec tee -a "$OUT") 2>&1; trap '' PIPE
  echo; echo "================ [$(ts)] receiver test: restore + resume report"
  echo on > $R/power/control; echo 0 > $TR/tracing_on
  grep -E 'rpm_(suspend|resume|return_int)' $TR/trace > /tmp/mt_trace
  echo "  real sleeps (suspend ret=0): $(grep 'rpm_return_int' /tmp/mt_trace | grep 'rpm_suspend' | grep -c 'ret=0')"
  awk '/ rpm_resume: / {match($0,/ ([0-9]+\.[0-9]+):/,t); start=t[1]; next} / rpm_return_int: .*rpm_resume[+]/ && start!="" {match($0,/ ([0-9]+\.[0-9]+):/,t); d=(t[1]-start)*1000; if (d>=1) {n++; s+=d; if (d>m) m=d}; start=""} END {if (n) {printf "  real wakes: %d | wake time (host side): avg %.1f ms, max %.1f ms\n", n, s/n, m} else print "  no wakes recorded"}' /tmp/mt_trace
  trace_off; rst ;;
*) echo "usage: $0 measure|restore|status" ;;
esac
