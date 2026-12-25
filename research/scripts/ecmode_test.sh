#!/bin/bash
# Slimbook EC mode (Silent/Normal/Turbo) x Fedora power mode, full-load test ON THE CHARGER. Temporary: restores both modes at the end.
# Each round: 15 s idle, 60 s all 16 cores (openssl sha256), 20 s one P-core, 40 s cool-down. Log: tests/ecmode_test.txt
OUT=~/powershock/logs/20261223_claude_readonly/tests/ecmode_test.txt
exec > >(trap '' INT TERM HUP; exec tee -a "$OUT") 2>&1; trap '' PIPE
EC=/sys/devices/platform/qc71_laptop; PP=org.freedesktop.UPower.PowerProfiles; PPO=/org/freedesktop/UPower/PowerProfiles
FAN=$(dirname $(grep -l qc71_laptop.hwmon.fan /sys/class/hwmon/hwmon*/name)); CT=$(dirname $(grep -lx coretemp /sys/class/hwmon/hwmon*/name))
E=/sys/class/powercap/intel-rapl:0/energy_uj; TMP=/tmp/claude-1001/s/008766454341/scratchpad/ecmode; mkdir -p $TMP
ts() { date +%H:%M:%S; }; ecname() { case $1 in 1) echo Silent;; 2) echo Normal;; 3) echo Turbo;; *) echo "?$1";; esac; }
lim() { python3 -I -c "
import os,struct
f=os.open('/dev/cpu/0/msr',os.O_RDONLY); v=struct.unpack('<Q',os.pread(f,8,0x64F))[0]
names={0:'PROCHOT',1:'thermal',5:'avg-thermal',6:'VR-thermal',7:'VR-current',8:'other',10:'PL1',11:'PL2',12:'max-turbo',13:'turbo-atten'}
print(','.join(n for b,n in names.items() if v>>(b+16)&1) or '-')"; }
clearlim() { python3 -I -c "
import os,struct
f=os.open('/dev/cpu/0/msr',os.O_RDWR); v=struct.unpack('<Q',os.pread(f,8,0x64F))[0]; os.pwrite(f,struct.pack('<Q',v & 0xFFFF),0x64F)" 2>/dev/null; }
avgf() { local s=0 n=0 c; for c in $(seq $1 $2); do s=$((s+$(cat /sys/devices/system/cpu/cpu$c/cpufreq/scaling_cur_freq))); n=$((n+1)); done; echo $((s/n/1000)); }
# sample every 2 s while a pid runs (or for N s): t W PcoreMHz EcoreMHz temp fan1 fan2 [oneCPU MHz]
sampler() { local pid=$1 secs=$2 one=$3 t=0 e0 e1; e0=$(cat $E); : > $TMP/s
  while :; do sleep 2; t=$((t+2)); e1=$(cat $E); [ $e1 -lt $e0 ] && e1=$e0
    echo "$t $(( (e1-e0)/2000 )) $(avgf 0 5) $(avgf 6 13) $(( $(cat $CT/temp1_input)/1000 )) $(cat $FAN/fan1_input) $(cat $FAN/fan2_input) $( [ -n "$one" ] && echo $(( $(cat /sys/devices/system/cpu/cpu$one/cpufreq/scaling_cur_freq)/1000 )) )" >> $TMP/s
    e0=$e1; if [ -n "$pid" ]; then kill -0 $pid 2>/dev/null || break; else [ $t -ge $secs ] && break; fi; done; }
# columns of $TMP/s: 1 t, 2 mW, 3 P MHz, 4 E MHz, 5 temp, 6 fan1, 7 fan2, 8 one-CPU MHz
summ() { awk -v mode=$1 '{n++; w[n]=$2/1000; p[n]=$3; e[n]=$4; if($5>tm)tm=$5; if($6>f1)f1=$6; if($7>f2)f2=$7; if($8>om)om=$8; os+=$8}
  END{ if(mode=="idle"){s=0; for(i=1;i<=n;i++){s+=w[i]}; printf "idle: %.1f W, %d C, fans %d/%d rpm", s/n, tm, f1, f2; exit}
       a=0; for(i=1;i<=5&&i<=n;i++){a+=w[i]}; a/=(i-1); b=0;c=0;pp=0;ee=0; for(i=(n>15?n-14:1);i<=n;i++){b+=w[i];pp+=p[i];ee+=e[i];c++}; mx=0; for(i=1;i<=n;i++) if(w[i]>mx)mx=w[i]
       if(mode=="all") printf "first 10 s %.1f W | last 30 s %.1f W (peak %.1f) | P-cores %.2f GHz, E-cores %.2f GHz | max %d C | fans max %d/%d rpm", a, b/c, mx, pp/c/1000, ee/c/1000, tm, f1, f2
       else printf "core max %.2f GHz, avg %.2f GHz | %.1f W | max %d C | fans max %d/%d rpm", om/1000, os/n/1000, b/c, tm, f1, f2 }' $TMP/s; }
score() { awk '/^sha256/{v=$NF; sub("k","",v); printf "%.0f MB/s", v/1000}' $1; }
restore() { trap '' INT TERM HUP; pkill -f 'openssl speed' 2>/dev/null; echo "[$(ts)] restore: EC -> $(ecname $ORIG_EC), Fedora -> $ORIG_FED"
  echo $ORIG_EC > $EC/performance_mode; busctl set-property $PP $PPO $PP ActiveProfile s "$ORIG_FED"; sleep 4
  echo "  now: EC $(ecname $(cat $EC/performance_mode)), Fedora $(busctl get-property $PP $PPO $PP ActiveProfile | awk '{print $2}' | tr -d '"') ($(tuned-adm active | awk '{print $NF}'))"; }
round() { local fed=$1 ec=$2
  busctl set-property $PP $PPO $PP ActiveProfile s $fed; echo $ec > $EC/performance_mode; sleep 5
  echo; echo "[$(ts)] ===== Fedora $fed ($(tuned-adm active | awk '{print $NF}'), EPP $(cat /sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference), turbo $( [ $(cat /sys/devices/system/cpu/intel_pstate/no_turbo) = 0 ] && echo on || echo off), min_perf $(cat /sys/devices/system/cpu/intel_pstate/min_perf_pct)%) + Slimbook $(ecname $(cat $EC/performance_mode)) (custom_tdp $(cat $EC/custom_tdp)) | start $(( $(cat $CT/temp1_input)/1000 )) C"
  sampler "" 14; echo "  $(summ idle)"
  local pc=$(for c in 0 1 2 3 4 5; do echo "$(cat /sys/devices/system/cpu/cpu$c/cpufreq/cpuinfo_max_freq) $c"; done | sort -n | tail -1 | cut -d' ' -f2)
  clearlim; openssl speed -multi 16 -seconds 60 -bytes 16384 sha256 > $TMP/o 2>/dev/null & local p=$!; sampler $p; wait $p
  echo "  ALL CORES: $(summ all) | score $(score $TMP/o) | limits hit: $(lim)"
  awk 'NR%5==0{printf "%ds:%.0fW/%.1fGHz/%dC ", $1, $2/1000, $3/1000, $5}' $TMP/s | sed 's/^/    timeline: /'; echo
  clearlim; taskset -c $pc openssl speed -seconds 20 -bytes 16384 sha256 > $TMP/o 2>/dev/null & p=$!; sampler $p "" $pc; wait $p
  echo "  ONE CORE (cpu$pc): $(summ one) | score $(score $TMP/o) | limits hit: $(lim)"
  sleep 40; }
[ "$(cat /sys/class/power_supply/AC0/online)" = 1 ] || { echo "charger not plugged in, aborting"; exit 1; }
ORIG_EC=$(cat $EC/performance_mode); ORIG_FED=$(busctl get-property $PP $PPO $PP ActiveProfile | awk '{print $2}' | tr -d '"')
echo; echo "================ [$(ts)] EC mode x Fedora mode test, charger, battery $(cat /sys/class/power_supply/BAT0/capacity)% | start: EC $(ecname $ORIG_EC), Fedora $ORIG_FED | RAPL PL1/PL2 $(( $(cat /sys/class/powercap/intel-rapl:0/constraint_0_power_limit_uw)/1000000 ))/$(( $(cat /sys/class/powercap/intel-rapl:0/constraint_1_power_limit_uw)/1000000 )) W"
trap restore EXIT; trap 'exit 1' INT TERM HUP
round performance 1; round performance 2; round performance 3
round balanced 1; round balanced 2; round balanced 3
round power-saver 3
echo; echo "[$(ts)] all rounds done"
