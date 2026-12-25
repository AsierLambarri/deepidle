#!/bin/bash
# Final checks before building the modes (battery): idle power with EPP 64 / 32 / 0 + Turbo (screen off), then Linux power limit obeyed? (Normal + 35 W, Silent + 20 W).
# Temporary: restores EPP, EPB, Slimbook mode, Linux power limits. Log: tests/modes_final_check.txt
OUT=~/powershock/logs/20261223_claude_readonly/tests/modes_final_check.txt
exec > >(trap '' INT TERM HUP; exec tee -a "$OUT") 2>&1; trap '' PIPE
EC=/sys/devices/platform/qc71_laptop; P=/sys/devices/system/cpu; IP=$P/intel_pstate; E=/sys/class/powercap/intel-rapl:0/energy_uj
RAPL="/sys/class/powercap/intel-rapl:0 /sys/class/powercap/intel-rapl-mmio:0"; CT=$(dirname $(grep -lx coretemp /sys/class/hwmon/hwmon*/name))
U=user; UENV="XDG_RUNTIME_DIR=/run/user/1001 WAYLAND_DISPLAY=wayland-1 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1001/bus"
TMP=/tmp/claude-1001/s/008766454341/scratchpad/mfc; mkdir -p $TMP; ts() { date +%H:%M:%S; }
screen() { sudo -u $U env $UENV kscreen-doctor --dpms $1 >/dev/null 2>&1; }
score() { awk '/^sha256/{v=$NF; sub("k","",v); printf "%.0f", v/1000}' $1; }
batavg() { local n=0 s=0 c v; for i in $(seq $1); do c=$(cat /sys/class/power_supply/BAT0/current_now); v=$(cat /sys/class/power_supply/BAT0/voltage_now); s=$((s + c/1000*v/1000)); n=$((n+1)); sleep 2; done; echo "$(( s/n/1000000 )).$(( (s/n%1000000)/100000 ))"; }
setx() { turbo_off=$1; for f in $P/cpu*/cpufreq/energy_performance_preference; do echo $2 > $f; done; for f in $P/cpu*/power/energy_perf_bias; do echo 15 > $f; done
  echo $turbo_off > $IP/no_turbo; echo $3 > $EC/performance_mode; for z in $RAPL; do echo $(( $4 * 1000000 )) > $z/constraint_0_power_limit_uw; echo $(( $4 * 1000000 )) > $z/constraint_1_power_limit_uw; done; sleep 4; }
lab() { echo "EPP $(cat $P/cpu0/cpufreq/energy_performance_preference), EPB $(cat $P/cpu0/power/energy_perf_bias), Slimbook $(cat $EC/performance_mode), Linux limit $(( $(cat /sys/class/powercap/intel-rapl:0/constraint_0_power_limit_uw)/1000000 ))/$(( $(cat /sys/class/powercap/intel-rapl:0/constraint_1_power_limit_uw)/1000000 )) W (mmio $(( $(cat /sys/class/powercap/intel-rapl-mmio:0/constraint_0_power_limit_uw)/1000000 )) W)"; }
idle() { setx 0 $2 3 90; echo "[$(ts)] -- $1 | $(lab)"; sleep 4
  turbostat --quiet --Summary --show Busy%,Pk%pc10,PkgWatt --interval 20 --num_iterations 1 2>&1 | tail -1 > $TMP/t & local tp=$!; local w=$(batavg 9); wait $tp; read b pc p < $TMP/t
  echo "    idle: laptop $w W | package $p W | PC10 $pc %"; }
load() { setx 0 $2 $3 $4; echo "[$(ts)] -- $1 | $(lab) | start $(( $(cat $CT/temp1_input)/1000 )) C"
  local i tot=0; for i in 1 2 3 4 5 6; do sleep 2; taskset -c 5 openssl speed -seconds 1 -bytes 16384 sha256 > $TMP/b 2>/dev/null; tot=$((tot+$(score $TMP/b))); done
  openssl speed -multi 16 -seconds 30 -bytes 16384 sha256 > $TMP/o 2>/dev/null & local p=$! t0=$(date +%s); sleep 10; local e1=$(cat $E); local w=$(batavg 9); wait $p; local e2=$(cat $E) t2=$(date +%s)
  echo "    bursts avg $((tot/6)) MB/s | all cores $(score $TMP/o) MB/s, package $(( (e2-e1)/1000/(t2-t0-10)/1000 )) W (after 10 s), laptop $w W, max $(( $(cat $CT/temp1_input)/1000 )) C"; sleep 15; }
restore() { trap '' INT TERM HUP; pkill -f 'openssl speed' 2>/dev/null; screen on; echo "[$(ts)] restore"
  for z in $RAPL; do echo ${O0[$z]} > $z/constraint_0_power_limit_uw; echo ${O1[$z]} > $z/constraint_1_power_limit_uw; done
  echo $O_EC > $EC/performance_mode; echo $O_NT > $IP/no_turbo; for f in $P/cpu*/cpufreq/energy_performance_preference; do echo $O_EPP > $f; done; for f in $P/cpu*/power/energy_perf_bias; do echo $O_EPB > $f; done
  echo "  now: turbo_off $(cat $IP/no_turbo), $(lab)"; }
[ "$(cat /sys/class/power_supply/AC0/online)" = 0 ] || { echo "charger plugged in: unplug first"; exit 1; }
declare -A O0 O1; for z in $RAPL; do O0[$z]=$(cat $z/constraint_0_power_limit_uw); O1[$z]=$(cat $z/constraint_1_power_limit_uw); done
O_EC=$(cat $EC/performance_mode); O_NT=$(cat $IP/no_turbo); O_EPP=$(cat $P/cpu0/cpufreq/energy_performance_preference); O_EPB=$(cat $P/cpu0/power/energy_perf_bias)
echo; echo "================ [$(ts)] final checks, battery $(cat /sys/class/power_supply/BAT0/capacity)% | original: turbo_off $O_NT, $(lab)"
trap restore EXIT; trap 'exit 1' INT TERM HUP
screen off; sleep 4
idle "EPP 64 + Turbo" 64; idle "EPP 32 + Turbo" 32; idle "EPP 0 + Turbo (reference)" 0
screen on
load "Normal + Linux limit 35 W" 128 2 35
load "Silent + Linux limit 20 W" 192 1 20
