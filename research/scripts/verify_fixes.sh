#!/bin/bash
# Verify the installed power fixes (§39). Log: tests/verify_fixes.txt
#   sudo bash verify_fixes.sh check            read-only: entry, table, tasks, HPET, SSD setting, Ethernet vs charger
#   sudo bash verify_fixes.sh awake            screen off 40 s, measure deep rest (meaningful on battery)
#   sudo bash verify_fixes.sh sleep [secs]     real sleep through systemd (runs the sleep hooks), wakes itself after secs (default 90)
OUT=~/powershock/logs/20261223_claude_readonly/tests/verify_fixes.txt
DBG=/sys/kernel/debug/pmc_core; U=user; UENV="XDG_RUNTIME_DIR=/run/user/1001 WAYLAND_DISPLAY=wayland-1 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1001/bus"
exec > >(trap '' INT TERM HUP; exec tee -a "$OUT") 2>&1; trap '' PIPE
ts() { date +%H:%M:%S; }; ac() { cat /sys/class/power_supply/AC0/online; }
screen() { sudo -u $U env $UENV kscreen-doctor --dpms $1 >/dev/null 2>&1; }
state() { echo "  $(/usr/local/sbin/powershock-boot status | tr '\n' ' ')"; echo "  $(/usr/local/sbin/powershock-ethernet status) | Ethernet port 1c.0: $(cat /sys/bus/pci/devices/0000:00:1c.0/power_state)"; }
batw() { [ "$(ac)" = 1 ] && { echo "  laptop W: n/a (charger)"; return; }; local n=0 s=0 c v
  for i in $(seq ${1:-18}); do c=$(cat /sys/class/power_supply/BAT0/current_now); v=$(cat /sys/class/power_supply/BAT0/voltage_now); s=$((s + c/1000*v/1000)); n=$((n+1)); sleep 2; done
  echo "  laptop (battery) $(( s/n/1000000 )).$(( (s/n%1000000)/100000 )) W avg"; }
echo; echo "================ [$(ts)] verify: $1 | AC=$(ac) battery=$(cat /sys/class/power_supply/BAT0/capacity)% | uptime $(uptime -p)"
case "$1" in
check)
  echo "  boot entry: $(grep -qw powershock=on /proc/cmdline && echo 'power fixes (powershock=on)' || echo 'STOCK entry')"
  echo "  kernel table override: $(journalctl -k -b --no-pager -o cat | grep -iE 'table upgrade|override' | head -2 | tr '\n' ' ')"
  echo "  tasks at boot:"; journalctl -b --no-pager -o cat -u powershock-boot -u powershock-ethernet-auto | grep -E '^powershock' | sed 's/^/    /'
  echo "  services: boot=$(systemctl is-enabled powershock-boot) eth-auto=$(systemctl is-enabled powershock-ethernet-auto) sleep=$(systemctl is-enabled powershock-sleep)"
  state
  echo "  SD reader link (must be untouched): $(lspci -vv -s 2d:00.0 | grep -oE 'LnkCtl:.*ASPM [^;]*' | head -1)"
  echo "  failed units: $(systemctl --failed --no-legend | wc -l) | default entry: $(grub2-editenv list | grep saved_entry | cut -d- -f2-)" ;;
awake)
  [ "$(ac)" = 1 ] && echo "  note: on the charger the Ethernet is on, so deep rest is expected to be blocked"
  state; screen off; trap 'screen on' EXIT; sleep 8; echo "[$(ts)] screen off, measuring 40 s"
  turbostat --quiet --Summary --show Busy%,Pkg%pc2,Pkg%pc6,Pkg%pc8,Pk%pc10,PkgWatt --interval 40 --num_iterations 1 2>&1 | sed 's/^/  /' &
  batw 19; wait; screen on; trap - EXIT ;;
sleep)
  secs=${2:-90}; state
  s0=$(cat $DBG/slp_s0_residency_usec); ok0=$(cat /sys/power/suspend_stats/success); f0=$(cat /sys/power/suspend_stats/fail); sub0=$(cat $DBG/substate_residencies)
  bat0=$(cat /sys/class/power_supply/BAT0/energy_now 2>/dev/null || cat /sys/class/power_supply/BAT0/charge_now); t0=$(date +%s)
  echo 0 > /sys/class/rtc/rtc0/wakealarm; echo +$secs > /sys/class/rtc/rtc0/wakealarm
  echo "[$(ts)] sleeping now through systemd, wakes itself in $secs s"; systemctl suspend
  for i in $(seq 600); do sleep 1; [ "$(cat /sys/power/suspend_stats/success)" != "$ok0" ] || [ "$(cat /sys/power/suspend_stats/fail)" != "$f0" ] && break; done
  sleep 6; t1=$(date +%s); s1=$(cat $DBG/slp_s0_residency_usec)
  echo "[$(ts)] awake again | success +$(( $(cat /sys/power/suspend_stats/success) - ok0 )) fail +$(( $(cat /sys/power/suspend_stats/fail) - f0 ))"
  slept=$(( $(cat /sys/power/suspend_stats/last_hw_sleep) )); echo "  deep sleep (S0ix): $(( (s1 - s0)/1000000 )) s of ~$secs s asleep (last_hw_sleep $(( slept/1000000 )) s)"
  echo "  substates during sleep:"; paste <(echo "$sub0") <(cat $DBG/substate_residencies) | awk 'NR>1 {d=$4-$2; if (d>0) print "    " $1, int(d/1000) " ms"}'
  echo "  wake reason: $(journalctl -k -b --since "-$((t1-t0+5))s" --no-pager -o cat | grep -iE 'wakeup|woken|PM: Triggering|rtc' | tail -2 | tr '\n' ' ')"
  echo "  sleep hooks:"; journalctl -b --since "-$((t1-t0+20))s" --no-pager -o cat -u powershock-sleep | grep -E '^powershock' | sed 's/^/    /'
  state ;;
*) echo "usage: $0 check|awake|sleep [secs]" ;;
esac
