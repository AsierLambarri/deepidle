#!/bin/bash
# Power-mode tuning test ON BATTERY. Part "idle" (screen off, hands off): idle + light load per candidate, Wi-Fi power saving on/off.
# Part "load": 1 s bursts + 30 s all cores per candidate. Temporary: restores everything. Log: tests/modes_test_bat.txt
#   sudo bash modes_test_bat.sh idle|load
OUT=~/powershock/logs/20261223_claude_readonly/tests/modes_test_bat.txt; HERE=~/powershock/logs/20261223_claude_readonly/scripts
exec > >(trap '' INT TERM HUP; exec tee -a "$OUT") 2>&1; trap '' PIPE
EC=/sys/devices/platform/qc71_laptop; P=/sys/devices/system/cpu; IP=$P/intel_pstate; E=/sys/class/powercap/intel-rapl:0/energy_uj; WL=wlp0s20f3
CT=$(dirname $(grep -lx coretemp /sys/class/hwmon/hwmon*/name)); FAN=$(dirname $(grep -l qc71_laptop.hwmon.fan /sys/class/hwmon/hwmon*/name))
U=user; UENV="XDG_RUNTIME_DIR=/run/user/1001 WAYLAND_DISPLAY=wayland-1 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1001/bus"
TMP=/tmp/claude-1001/s/008766454341/scratchpad/modesb; mkdir -p $TMP; ts() { date +%H:%M:%S; }
screen() { sudo -u $U env $UENV kscreen-doctor --dpms $1 >/dev/null 2>&1; }
ecname() { case $1 in 1) echo Silent;; 2) echo Normal;; 3) echo Turbo;; *) echo "?$1";; esac; }
score() { awk '/^sha256/{v=$NF; sub("k","",v); printf "%.0f", v/1000}' $1; }
batavg() { local n=0 s=0 c v; for i in $(seq $1); do c=$(cat /sys/class/power_supply/BAT0/current_now); v=$(cat /sys/class/power_supply/BAT0/voltage_now); s=$((s + c/1000*v/1000)); n=$((n+1)); sleep 2; done; echo "$(( s/n/1000000 )).$(( (s/n%1000000)/100000 ))"; }
set_cand() { echo $1 > $IP/no_turbo; for f in $P/cpu*/cpufreq/energy_performance_preference; do echo $2 > $f; done; echo $ORIG_MINPERF > $IP/min_perf_pct
  echo $3 > $EC/performance_mode; iw dev $WL set power_save $4; for f in $P/cpu*/power/energy_perf_bias; do echo ${5:-15} > $f; done; sleep 4; }
label() { echo "turbo $( [ $(cat $IP/no_turbo) = 0 ] && echo on || echo off), EPP $(cat $P/cpu0/cpufreq/energy_performance_preference), EPB $(cat $P/cpu0/power/energy_perf_bias), Slimbook $(ecname $(cat $EC/performance_mode)), Wi-Fi PS $(iw dev $WL get power_save | awk '{print $NF}')"; }
measure() { # secs label: laptop W (battery) + package W + PC10 over secs
  turbostat --quiet --Summary --show Busy%,Pk%pc10,PkgWatt --interval $1 --num_iterations 1 2>&1 | tail -1 > $TMP/t & local tp=$!
  local w=$(batavg $(( $1/2 - 1 ))); wait $tp; read busy pc10 pkg < $TMP/t; echo "laptop $w W | package $pkg W | busy $busy % | PC10 $pc10 %"; }
idlecand() { set_cand $2 $3 $4 $5 $6; echo "[$(ts)] -- $1 | $(label)"; sleep 4
  echo "    idle:  $(measure 20)"
  python3 -I $HERE/light_load.py 20 > $TMP/l & local lp=$!; echo "    light: $(measure 20) | $(wait $lp; cat $TMP/l)"; }
loadcand() { set_cand $2 $3 $4 $5 $6; echo "[$(ts)] -- $1 | $(label) | start $(( $(cat $CT/temp1_input)/1000 )) C"
  local i tot=0; for i in 1 2 3 4 5 6; do sleep 2; taskset -c 5 openssl speed -seconds 1 -bytes 16384 sha256 > $TMP/b 2>/dev/null; tot=$((tot+$(score $TMP/b))); done
  openssl speed -multi 16 -seconds 30 -bytes 16384 sha256 > $TMP/o 2>/dev/null & local p=$! e0=$(cat $E) t0=$(date +%s); sleep 10; local e1=$(cat $E) w=$(batavg 9); wait $p; local e2=$(cat $E) t2=$(date +%s)
  echo "    bursts avg $((tot/6)) MB/s | all cores $(score $TMP/o) MB/s, package $(( (e2-e1)/1000/(t2-t0-10) /1000 )) W (after 10 s), laptop $w W, max $(( $(cat $CT/temp1_input)/1000 )) C, fan $(cat $FAN/fan1_input)"; sleep 20; }
restore() { trap '' INT TERM HUP; pkill -f 'openssl speed' 2>/dev/null; pkill -f light_load.py 2>/dev/null; screen on; echo "[$(ts)] restore"
  echo $ORIG_EC > $EC/performance_mode; echo $ORIG_NT > $IP/no_turbo; echo $ORIG_MINPERF > $IP/min_perf_pct; for f in $P/cpu*/cpufreq/energy_performance_preference; do echo $ORIG_EPP > $f; done
  iw dev $WL set power_save $ORIG_PS; for f in $P/cpu*/power/energy_perf_bias; do echo $ORIG_EPB > $f; done; echo "  now: $(label), min_perf $(cat $IP/min_perf_pct)"; }
[ "$(cat /sys/class/power_supply/AC0/online)" = 0 ] || { echo "charger plugged in: unplug it first"; exit 1; }
ORIG_EC=$(cat $EC/performance_mode); ORIG_NT=$(cat $IP/no_turbo); ORIG_MINPERF=$(cat $IP/min_perf_pct); ORIG_EPP=$(cat $P/cpu0/cpufreq/energy_performance_preference); ORIG_PS=$(iw dev $WL get power_save | awk '{print $NF}'); ORIG_EPB=$(cat $P/cpu0/power/energy_perf_bias)
echo; echo "================ [$(ts)] battery test: $1 | battery $(cat /sys/class/power_supply/BAT0/capacity)% | original: $(label) ($(tuned-adm active | awk '{print $NF}'))"
trap restore EXIT; trap 'exit 1' INT TERM HUP
case "$1" in
idle)
  screen off; sleep 5
  idlecand "A today's Power saver"               1 power 1 on  15
  idlecand "D6 today's Balanced (EPP 128, EPB 6)" 0 128   1 off 6
  idlecand "C new Power saver (EPP 192, Silent)"  0 192   1 off 15
  idlecand "N new Balanced (EPP 128, EPB 15, Normal)" 0 128 2 off 15
  idlecand "F EPP 0, Silent"                      0 0     1 off 15
  idlecand "T new Performance (EPP 0, Turbo)"     0 0     3 off 15
  GW=$(ip route show default dev $WL | awk '{print $3; exit}'); set_cand 0 192 1 on 15
  echo "[$(ts)] -- Wi-Fi power saving ON:  idle $(measure 20) | ping router $(ping -I $WL -c 20 -i 0.5 -q $GW | tail -1 | cut -d= -f2)"
  set_cand 0 192 1 off 15
  echo "[$(ts)] -- Wi-Fi power saving OFF: idle $(measure 20) | ping router $(ping -I $WL -c 20 -i 0.5 -q $GW | tail -1 | cut -d= -f2)" ;;
load)
  loadcand "A today's Power saver"               1 power 1 on  15
  loadcand "D6 today's Balanced (EPP 128, EPB 6)" 0 128   1 off 6
  loadcand "C new Power saver (EPP 192, Silent)"  0 192   1 off 15
  loadcand "N new Balanced (EPP 128, EPB 15, Normal)" 0 128 2 off 15
  loadcand "T new Performance (EPP 0, Turbo)"     0 0     3 off 15 ;;
*) echo "usage: $0 idle|load" ;;
esac
