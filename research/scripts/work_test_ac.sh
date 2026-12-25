#!/bin/bash
# Working + full-power test ON THE CHARGER (24 Dec). Video full-screen, charger plugged in, hands off. Run: sudo bash work_test_ac.sh
# Same as the battery test: rounds 1-3 power-saver / balanced / performance WITH the awake fixes, round 4 balanced WITHOUT. Also logs the CPU limit-reason register (MSR 0x64F).
# Each round: 120 s video only; 90 s video + all 16 cores (openssl sha256); 30 s video + 1 core; 30 s cool-down.
# Everything restored at the end (power mode balanced, LTR, Ethernet). Temporary only.
OUT=~/powershock/logs/20261223_claude_readonly/tests/work_test_ac.txt
DBG=/sys/kernel/debug/pmc_core; ETH=0000:2c:00.0; RP=0000:00:1c.0; BUS=/sys/class/pci_bus/0000:2c; LTR_IDX=41
PP=org.freedesktop.UPower.PowerProfiles; PPO=/org/freedesktop/UPower/PowerProfiles; C0=/sys/devices/system/cpu/cpu0/cpufreq
FAN=$(dirname $(grep -l qc71_laptop.hwmon.fan /sys/class/hwmon/hwmon*/name)); CT=$(dirname $(grep -lx coretemp /sys/class/hwmon/hwmon*/name))
ts() { date +%H:%M:%S; }
st() { local d=/sys/bus/pci/devices/$1; [ -e $d ] || { echo "  $1 absent"; return; }; echo "  $1 $(cat $d/power_state) rt=$(cat $d/power/runtime_status) drv=$(basename "$(readlink $d/driver 2>/dev/null)")"; }
modeinfo() { echo "  mode=$(busctl get-property $PP $PPO $PP ActiveProfile | awk '{print $2}') tuned=$(tuned-adm active | awk '{print $NF}') governor=$(cat $C0/scaling_governor) EPP=$(cat $C0/energy_performance_preference) no_turbo=$(cat /sys/devices/system/cpu/intel_pstate/no_turbo) min_perf_pct=$(cat /sys/devices/system/cpu/intel_pstate/min_perf_pct) PL1/PL2=$(( $(cat /sys/class/powercap/intel-rapl:0/constraint_0_power_limit_uw)/1000000 ))/$(( $(cat /sys/class/powercap/intel-rapl:0/constraint_1_power_limit_uw)/1000000 )) W"; }
setmode() { echo "[$(ts)] power mode -> $1"; busctl set-property $PP $PPO $PP ActiveProfile s $1; sleep 6; modeinfo; }
audio() { echo "audio=$(cat /sys/bus/pci/devices/0000:00:1f.3/power/runtime_status)"; }
lim() { python3 -I -c "
import os,struct
f=os.open('/dev/cpu/0/msr',os.O_RDONLY); v=struct.unpack('<Q',os.pread(f,8,0x64F))[0]
names={0:'PROCHOT',1:'thermal',4:'residency',5:'avg-thermal',6:'VR-thermal',7:'VR-current',8:'other',10:'PL1',11:'PL2',12:'max-turbo',13:'turbo-attenuation'}
now=[n for b,n in names.items() if v>>b&1]; log=[n for b,n in names.items() if v>>(b+16)&1]
print(f'0x{v:08x} now={now or \"-\"} logged={log or \"-\"}')"; }
clearlim() { python3 -I -c "
import os,struct
f=os.open('/dev/cpu/0/msr',os.O_RDWR); v=struct.unpack('<Q',os.pread(f,8,0x64F))[0]; os.pwrite(f,struct.pack('<Q',v & 0xFFFF),0x64F)" 2>/dev/null; }
thr() { local s=0; for f in /sys/devices/system/cpu/cpu*/thermal_throttle/core_throttle_count; do s=$((s+$(cat $f))); done; echo "$s $(cat /sys/devices/system/cpu/cpu0/thermal_throttle/package_throttle_count)"; }
sampler() { local end=$(( $(date +%s) + $1 )) n=0 s=0 fmax=0 tmax=0 c v f1 f2 t
  while [ $(date +%s) -lt $end ]; do c=$(cat /sys/class/power_supply/BAT0/current_now); v=$(cat /sys/class/power_supply/BAT0/voltage_now); s=$((s + c/1000*v/1000)); n=$((n+1))
    f1=$(cat $FAN/fan1_input); f2=$(cat $FAN/fan2_input); [ $f1 -gt $fmax ] && fmax=$f1; [ $f2 -gt $fmax ] && fmax=$f2
    t=$(( $(cat $CT/temp1_input)/1000 )); [ $t -gt $tmax ] && tmax=$t; sleep 2; done
  echo "  laptop $(( s/n/1000000 )).$(( (s/n%1000000)/100000 )) W avg | fan max $fmax rpm | CPU temp max $tmax C"; }
measure() { local label=$1 secs=$2; shift 2; local T0 T1 R0 R1 W0 W1 score=""
  echo "[$(ts)] -- $label (${secs} s) $(audio)"; T0=$(thr); R0=$(cat /sys/class/drm/card1/gt/gt0/rc6_residency_ms); W0=$(date +%s%3N)
  sampler $secs > /tmp/wt_s & local sp=$!
  turbostat --quiet --show CPU,Busy%,Bzy_MHz,Pkg%pc2,Pk%pc10,PkgWatt,CorWatt,GFXWatt,PkgTmp --interval $secs --num_iterations 1 > /tmp/wt_t 2>&1 & local tp=$!
  clearlim; if [ $# -gt 0 ]; then ( sleep $((secs/2)); echo "  CPU limit reasons mid-run: $(lim)" ) & score=$("$@" 2>/dev/null | awk '/^sha256/{print $NF}'); wait; fi
  wait $tp; wait $sp; T1=$(thr); R1=$(cat /sys/class/drm/card1/gt/gt0/rc6_residency_ms); W1=$(date +%s%3N)
  awk 'NR==1{for(i=1;i<=NF;i++)h[$i]=i; next} $1=="-"{printf "  CPU busy %s%% | avg MHz %s | pc2 %s%% pc10 %s%% | Pkg %s W (cores %s, GPU %s) | PkgTmp %s C\n", $(h["Busy%"]), $(h["Bzy_MHz"]), $(h["Pkg%pc2"]), $(h["Pk%pc10"]), $(h["PkgWatt"]), $(h["CorWatt"]), $(h["GFXWatt"]), $(h["PkgTmp"])} $1!="-" && $(h["Busy%"])>50 {if ($(h["Bzy_MHz"])>m) m=$(h["Bzy_MHz"])} END{if (m) print "  fastest busy core: " m " MHz"}' /tmp/wt_t
  cat /tmp/wt_s; echo "  GPU asleep $(( 100*(R1-R0)/(W1-W0) ))% | thermal throttle events (cores, package): +$(( ${T1% *} - ${T0% *} )), +$(( ${T1#* } - ${T0#* } ))"
  [ -n "$score" ] && echo "  >> SCORE sha256: $(echo "${score%k}/1000" | bc) MB/s"; }
eth_off() { echo "[$(ts)] Ethernet off"; ETH_CHANGED=1; echo 1 > /sys/bus/pci/devices/$ETH/remove
  for i in $(seq 20); do [ "$(cat /sys/bus/pci/devices/$RP/power_state)" = D3cold ] && break; sleep 0.5; done; }
eth_on() { echo "[$(ts)] Ethernet on"; echo on > /sys/bus/pci/devices/$RP/power/control
  for i in $(seq 20); do [ "$(cat /sys/bus/pci/devices/$RP/power_state)" = D0 ] && break; sleep 0.25; done; sleep 1
  for i in $(seq 5); do echo 1 > $BUS/rescan; sleep 1; [ -e /sys/bus/pci/devices/$ETH ] && break; done
  for i in $(seq 20); do [ -e /sys/bus/pci/devices/$ETH/driver ] && break; sleep 0.5; done
  echo auto > /sys/bus/pci/devices/$RP/power/control; st $ETH
  [ -e /sys/bus/pci/devices/$ETH/driver ] && ETH_CHANGED=0 || echo "  !!! Ethernet did not come back (reboot fixes it)"; }
fixes_on() { echo "[$(ts)] fixes ON: SSD LTR ignore + Ethernet removed"; LTR_CHANGED=1; echo $LTR_IDX > $DBG/ltr_ignore; eth_off; }
fixes_off() { echo "[$(ts)] fixes OFF"; [ "$LTR_CHANGED" = 1 ] && { echo $LTR_IDX > $DBG/ltr_restore; LTR_CHANGED=0; }; [ "$ETH_CHANGED" = 1 ] && eth_on; }
restore() { trap '' INT TERM HUP; echo "[$(ts)] === RESTORE"; pkill -f 'openssl speed' 2>/dev/null
  [ "$MODE_CHANGED" = 1 ] && { busctl set-property $PP $PPO $PP ActiveProfile s "$ORIG_MODE"; sleep 6; MODE_CHANGED=0; }
  fixes_off; echo "[$(ts)] === FINAL STATE"; modeinfo; echo "  LTR41 ignore=$(grep -E "^$LTR_IDX\s" $DBG/ltr_show | awk '{print $NF}')"; st $ETH; ip -br link show wlp0s20f3; }
round() { echo; echo "================ [$(ts)] ROUND: $1"
  [ $(cat /sys/class/power_supply/BAT0/capacity) -lt 12 ] && { echo "battery below 12 %, stopping"; exit 1; }
  [ "$(cat /sys/class/power_supply/AC*/online)" = 0 ] && echo "  !!! charger NOT plugged in during this round"
  MODE_CHANGED=1; setmode $2
  measure "video only" 120
  measure "video + ALL 16 cores busy" 90 openssl speed -multi 16 -seconds 90 -bytes 16384 sha256
  measure "video + 1 core busy" 30 openssl speed -seconds 30 -bytes 16384 sha256
  echo "[$(ts)] cool-down 30 s"; sleep 30; }

exec > >(trap '' INT TERM HUP; exec tee "$OUT") 2>&1; trap '' PIPE
echo "[$(ts)] Working + full-power test ON CHARGER, battery $(cat /sys/class/power_supply/BAT0/capacity)%"
for i in $(seq 45); do [ "$(cat /sys/class/power_supply/AC*/online)" = 1 ] && break; [ $i = 1 ] && echo "  waiting for the charger to be plugged in..."; sleep 2; done
[ "$(cat /sys/class/power_supply/AC*/online)" = 1 ] || { echo "charger not plugged in, aborting (nothing changed)"; exit 1; }
[ -e /sys/bus/pci/devices/$ETH/driver ] && grep -qE "^$LTR_IDX\s+PMC1:SOUTHPORT_E.*LTR_IGNORE: 0" $DBG/ltr_show || { echo "unexpected state, aborting"; exit 1; }
echo "  $(audio) (active = video sound playing)"; ORIG_MODE=$(busctl get-property $PP $PPO $PP ActiveProfile | awk '{print $2}' | tr -d '"'); modeinfo
trap restore EXIT; trap 'exit 1' INT TERM HUP
fixes_on
round "1/4 power-saver, fixes ON, charger" power-saver
round "2/4 balanced, fixes ON, charger" balanced
round "3/4 performance, fixes ON, charger" performance
echo; fixes_off
round "4/4 balanced, NO fixes, charger" balanced
restore; trap - EXIT; echo "[$(ts)] DONE"
