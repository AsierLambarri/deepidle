#!/bin/bash
# Read-only live monitor (changes nothing). Samples every 3 s. Run: sudo bash live_check.sh [seconds]
OUT=~/powershock/logs/20261223_claude_readonly/tests/live_check.txt; DUR=${1:-210}; TMP=$(mktemp -d)
exec > >(tee "$OUT") 2>&1
T0=$(date +%s.%N); echo "start $(date '+%F %T') (t=0), ${DUR}s, AC=$(cat /sys/class/power_supply/AC*/online)"
el() { echo "$(date +%s.%N) - $T0" | bc | xargs printf "%5.0f"; }
rt() { cat /sys/bus/pci/devices/0000:$1/power/runtime_status | cut -c1-4; }
usbs() { for d in /sys/bus/usb/devices/[0-9]-[0-9]*; do [ -e $d/idVendor ] || continue; case ${d##*/} in 3-10|3-3|3-5|4-2) continue;; esac
  printf "%s[%s:%s] " "${d##*/}" "$(cut -c1-16 $d/product 2>/dev/null)" "$(cut -c1-4 $d/power/runtime_status)"; done; }
turbostat --quiet --Summary --show Busy%,Pkg%pc2,Pkg%pc6,Pkg%pc8,Pk%pc10,PkgWatt,GFXWatt --interval 10 --num_iterations $((DUR/10)) > $TMP/ts 2>&1 &
TSP=$!
R0=$(cat /sys/class/drm/card1/gt/gt0/rc6_residency_ms); W0=$(date +%s%3N)
echo "    t | ethernet            | audio      | GPU asleep | xHCI 14.0/0d.0 | battery | extra USB devices"
while :; do
  sleep 3; R1=$(cat /sys/class/drm/card1/gt/gt0/rc6_residency_ms); W1=$(date +%s%3N)
  e=$(cat /sys/class/net/enp44s0/operstate); sp=$(cat /sys/class/net/enp44s0/speed 2>/dev/null); [ "$e" = up ] && e="up ${sp}Mb" || e="no cable"
  au="$(rt 00:1f.3)/$(cut -c1-4 /sys/bus/hdaudio/devices/hdaudioC0D0/power/runtime_status)"
  g=$(( 100*(R1-R0)/(W1-W0) )); R0=$R1; W0=$W1
  w=$(echo "scale=1; $(cat /sys/class/power_supply/BAT0/current_now)*$(cat /sys/class/power_supply/BAT0/voltage_now)/10^12" | bc)
  printf "%s | %-8s eth=%s | %-10s | %8s%% | %s/%s      | %5s W | %s\n" "$(el)" "$e" "$(rt 2c:00.0)" "$au" "$g" "$(rt 00:14.0)" "$(rt 00:0d.0)" "$w" "$(usbs)"
  [ $(echo "$(date +%s) - ${T0%.*} >= $DUR" | bc) = 1 ] && break
done
wait $TSP; echo; echo "turbostat, 10 s blocks (row 1 = t 0-10 s, row 2 = 10-20 s, ...):"; cat $TMP/ts
echo; echo "kernel messages during the run:"; journalctl -k --no-pager -o short-precise --since "@${T0%.*}" | grep -vE 'audit' | cut -c1-160
echo; echo "disks now:"; lsblk -d -o NAME,TRAN,SIZE,MODEL | grep -vE 'zram'
for d in /sys/bus/usb/devices/[0-9]-[0-9]*; do [ -e $d/idVendor ] && case ${d##*/} in 3-10|3-3|3-5|4-2) ;; *) echo "${d##*/} $(cat $d/idVendor):$(cat $d/idProduct) $(cat $d/product 2>/dev/null) ctl=$(cat $d/power/control) delay=$(cat $d/power/autosuspend_delay_ms 2>/dev/null)ms rt=$(cat $d/power/runtime_status) driver=$(ls $d/*/driver -d 2>/dev/null | xargs -r -n1 readlink | xargs -r -n1 basename | sort -u | tr '\n' ' ')";; esac; done
rm -rf $TMP
