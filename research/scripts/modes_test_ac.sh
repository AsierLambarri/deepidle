#!/bin/bash
# Power-mode tuning test ON THE CHARGER: eagerness (EPP), turbo, Slimbook EC mode, Slimbook custom power limit (Ultra).
# Per candidate: 6 x 1 s single-core bursts (2 s gaps), 15 s one core, 30 s (Ultra: 60 s) all cores, 25 s cool. Logs battery charging power too.
# Temporary: saves and restores EPP, turbo, min_perf, Slimbook mode and custom limit. Log: tests/modes_test_ac.txt
OUT=~/powershock/logs/20261223_claude_readonly/tests/modes_test_ac.txt
exec > >(trap '' INT TERM HUP; exec tee -a "$OUT") 2>&1; trap '' PIPE
EC=/sys/devices/platform/qc71_laptop; P=/sys/devices/system/cpu; IP=$P/intel_pstate; E=/sys/class/powercap/intel-rapl:0/energy_uj
FAN=$(dirname $(grep -l qc71_laptop.hwmon.fan /sys/class/hwmon/hwmon*/name)); CT=$(dirname $(grep -lx coretemp /sys/class/hwmon/hwmon*/name))
TMP=/tmp/claude-1001/s/008766454341/scratchpad/modes; mkdir -p $TMP; ts() { date +%H:%M:%S; }
ecname() { case $1 in 1) echo Silent;; 2) echo Normal;; 3) echo Turbo;; *) echo "?$1";; esac; }
lim() { python3 -I -c "
import os,struct
f=os.open('/dev/cpu/0/msr',os.O_RDONLY); v=struct.unpack('<Q',os.pread(f,8,0x64F))[0]
names={0:'PROCHOT',1:'thermal',8:'other',10:'PL1',11:'PL2',12:'max-turbo'}
print(','.join(n for b,n in names.items() if v>>(b+16)&1) or '-')"; }
clearlim() { python3 -I -c "
import os,struct
f=os.open('/dev/cpu/0/msr',os.O_RDWR); v=struct.unpack('<Q',os.pread(f,8,0x64F))[0]; os.pwrite(f,struct.pack('<Q',v & 0xFFFF),0x64F)" 2>/dev/null; }
batw() { awk -v c=$(cat /sys/class/power_supply/BAT0/current_now) -v v=$(cat /sys/class/power_supply/BAT0/voltage_now) -v s=$(cat /sys/class/power_supply/BAT0/status) 'BEGIN{w=c/1e6*v/1e6; if(s=="Discharging")w=-w; printf "%.1f", w}'; }
avgf() { local s=0 n=0 c; for c in $(seq $1 $2); do s=$((s+$(cat $P/cpu$c/cpufreq/scaling_cur_freq))); n=$((n+1)); done; echo $((s/n/1000)); }
score() { awk '/^sha256/{v=$NF; sub("k","",v); printf "%.0f", v/1000}' $1; }
set_cand() { # no_turbo epp ec custom_tdp
  echo $1 > $IP/no_turbo; for f in $P/cpu*/cpufreq/energy_performance_preference; do echo $2 > $f; done
  echo $ORIG_MINPERF > $IP/min_perf_pct; echo $3 > $EC/performance_mode; echo "$4" > $EC/custom_tdp; sleep 3; }
bursts() { local i e0 e1 t0 t1 tot=0 en=0; for i in 1 2 3 4 5 6; do sleep 2; e0=$(cat $E); t0=$(date +%s%N)
    taskset -c 5 openssl speed -seconds 1 -bytes 16384 sha256 > $TMP/b 2>/dev/null; t1=$(date +%s%N); e1=$(cat $E)
    tot=$((tot+$(score $TMP/b))); en=$((en+(e1-e0)/1000)); done
  echo "bursts (6 x 1 s, one core): avg $((tot/6)) MB/s, $((en/6)) mJ per burst"; }
sampler() { local pid=$1 one=$2 t=0 e0 e1 hot=0; e0=$(cat $E); : > $TMP/s
  while kill -0 $pid 2>/dev/null; do sleep 2; t=$((t+2)); e1=$(cat $E); tc=$(( $(cat $CT/temp1_input)/1000 ))
    echo "$t $(( (e1-e0)/2000 )) $(avgf 0 5) $(avgf 6 13) $tc $(cat $FAN/fan1_input) $(batw) $( [ -n "$one" ] && echo $(( $(cat $P/cpu$one/cpufreq/scaling_cur_freq)/1000 )) )" >> $TMP/s; e0=$e1
    [ $tc -ge 97 ] && { pkill -f 'openssl speed'; echo "  !!! package reached $tc C: load stopped"; }; done; }
summ() { awk -v mode=$1 '{n++; w[n]=$2/1000; p[n]=$3; e[n]=$4; if($5>tm)tm=$5; if($6>f1)f1=$6; bw[n]=$7; os+=$8}
  END{ s=(n>10?n-9:1); b=0;c=0;pp=0;ee=0;bb=0; for(i=s;i<=n;i++){b+=w[i];pp+=p[i];ee+=e[i];bb+=bw[i];c++}
       if(mode=="all") printf "%.1f W sustained | P %.2f / E %.2f GHz | max %d C | fan %d rpm | battery %+.1f W", b/c, pp/c/1000, ee/c/1000, tm, f1, bb/c
       else printf "avg %.2f GHz | %.1f W", os/n/1000, b/c }' $TMP/s; }
cand() { local name=$1 secs=$6; set_cand $2 $3 $4 "$5"
  echo; echo "[$(ts)] ===== $name | turbo $( [ $(cat $IP/no_turbo) = 0 ] && echo on || echo off), EPP $(cat $P/cpu0/cpufreq/energy_performance_preference), min_perf $(cat $IP/min_perf_pct)%, Slimbook $(ecname $(cat $EC/performance_mode)), custom limit $(cat $EC/custom_tdp) | start $(( $(cat $CT/temp1_input)/1000 )) C, battery $(batw) W ($(cat /sys/class/power_supply/BAT0/capacity)%)"
  echo "  $(bursts)"
  clearlim; taskset -c 5 openssl speed -seconds 15 -bytes 16384 sha256 > $TMP/o 2>/dev/null & local p=$!; sampler $p 5; wait $p
  echo "  one core 15 s: $(score $TMP/o) MB/s | $(summ one) | limits: $(lim)"
  clearlim; openssl speed -multi 16 -seconds $secs -bytes 16384 sha256 > $TMP/o 2>/dev/null & p=$!; sampler $p; wait $p
  echo "  all cores ${secs} s: $(score $TMP/o) MB/s | $(summ all) | limits: $(lim)"
  awk 'NR%5==0{printf "%ds:%.0fW/%dC/bat%+.0fW ", $1, $2/1000, $5, $7}' $TMP/s | sed 's/^/    timeline: /'; echo
  sleep 25; }
restore() { trap '' INT TERM HUP; pkill -f 'openssl speed' 2>/dev/null; echo "[$(ts)] restore"
  echo "$ORIG_TDP" > $EC/custom_tdp; echo $ORIG_EC > $EC/performance_mode; echo $ORIG_NT > $IP/no_turbo; echo $ORIG_MINPERF > $IP/min_perf_pct
  for f in $P/cpu*/cpufreq/energy_performance_preference; do echo $ORIG_EPP > $f; done
  echo "  now: turbo_off=$(cat $IP/no_turbo) EPP=$(cat $P/cpu0/cpufreq/energy_performance_preference) min_perf=$(cat $IP/min_perf_pct) Slimbook=$(ecname $(cat $EC/performance_mode)) custom=$(cat $EC/custom_tdp)"; }
[ "$(cat /sys/class/power_supply/AC0/online)" = 1 ] || { echo "charger not plugged in, aborting"; exit 1; }
ORIG_EC=$(cat $EC/performance_mode); ORIG_TDP=$(cat $EC/custom_tdp); ORIG_NT=$(cat $IP/no_turbo); ORIG_MINPERF=$(cat $IP/min_perf_pct); ORIG_EPP=$(cat $P/cpu0/cpufreq/energy_performance_preference)
echo; echo "================ [$(ts)] power-mode tuning test, charger | original: turbo_off=$ORIG_NT EPP=$ORIG_EPP min_perf=$ORIG_MINPERF Slimbook=$(ecname $ORIG_EC) custom=$ORIG_TDP ($(tuned-adm active | awk '{print $NF}'))"
trap restore EXIT; trap 'exit 1' INT TERM HUP
cand "A today's Power saver (turbo off)"      1 power 1 "0 0 0" 30
cand "B turbo on, EPP 255 (power)"            0 255   1 "0 0 0" 30
cand "C turbo on, EPP 192 (balance_power)"    0 192   1 "0 0 0" 30
cand "D turbo on, EPP 128 (Fedora Balanced)"  0 128   1 "0 0 0" 30
cand "E turbo on, EPP 64"                     0 64    1 "0 0 0" 30
cand "F turbo on, EPP 0 (performance)"        0 0     1 "0 0 0" 30
cand "G EPP 0 + Slimbook Normal"              0 0     2 "0 0 0" 30
cand "H EPP 0 + Slimbook Turbo"               0 0     3 "0 0 0" 30
cand "U1 Ultra: Turbo + limit 55/65/120"      0 0     3 "55 65 120" 60
cand "U2 Ultra: Turbo + limit 65/80/120"      0 0     3 "65 80 120" 60
cand "U3 Ultra: Turbo + limit 80/90/120"      0 0     3 "80 90 120" 60
cand "S Silent + limit 65/80/120"             0 0     1 "65 80 120" 60
echo; echo "[$(ts)] all candidates done"
