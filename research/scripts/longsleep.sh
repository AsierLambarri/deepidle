#!/bin/bash
# Long real sleep (lid closed) WITH the sleep fixes: v3 boot + Ethernet removed + HPET stopped. Started detached:
#   sudo systemd-run --unit=powershock-longsleep --collect /bin/bash longsleep.sh [nofix]
#   nofix = comparison run on the normal boot: applies NO fixes, only measures.
# Arms the fixes, waits for the lid-close sleep, logs every wake-up, restores everything once the lid is open after a sleep
# (or when the lid is open 30 min after arming without any sleep). Stop early: sudo systemctl stop powershock-longsleep. A reboot also undoes everything.
OUT=~/powershock/logs/20261223_claude_readonly/tests/longsleep_fixes.txt
DBG=/sys/kernel/debug/pmc_core; ETH=0000:2c:00.0; RP=0000:00:1c.0; BUS=/sys/class/pci_bus/0000:2c
LID=$(ls /proc/acpi/button/lid/*/state | head -1); SS=/sys/power/suspend_stats; B=/sys/class/power_supply/BAT0
NOFIX=0; [ "$1" = nofix ] && { NOFIX=1; OUT=${OUT%_fixes.txt}_nofix.txt; }
exec >> "$OUT" 2>&1
ts() { date '+%F %H:%M:%S'; }
st() { local d=/sys/bus/pci/devices/$1; [ -e $d ] || { echo "  $1 absent"; return; }; echo "  $1 $(cat $d/power_state) rt=$(cat $d/power/runtime_status) drv=$(basename "$(readlink $d/driver 2>/dev/null)")"; }
lid() { awk '{print $2}' $LID; }
ac() { cat /sys/class/power_supply/AC*/online; }
snap() { echo "bat=$(cat $B/capacity)% charge=$(cat $B/charge_now)uAh V=$(cat $B/voltage_now) AC=$(ac) | suspends=$(cat $SS/success) fails=$(cat $SS/fail) hw_sleep_total=$(( $(cat $SS/total_hw_sleep)/1000000 ))s | lid=$(lid)"; }
hpet() { python3 -I - "$1" <<'PY'
import mmap,os,sys,time
f=os.open('/dev/mem',os.O_RDWR|os.O_SYNC); m=mmap.mmap(f,4096,offset=0xFED00000); v=memoryview(m).cast('I')
r=lambda o:v[o//4]; r64=lambda o:r(o)|(r(o+4)<<32)
cmd=sys.argv[1]; g=r(0x10)
if cmd=='stop' and g!=1: print(f"  HPET GEN_CONF=0x{g:x}, expected 0x1: not touching"); sys.exit(1)
if cmd=='stop': v[0x10//4]=g&~1
if cmd=='start': v[0x10//4]=r(0x10)|1
c1=r64(0xF0); time.sleep(0.05); c2=r64(0xF0); n=((r(0)>>8)&0x1f)+1
match=[i for i in range(n) if r64(0x108+0x20*i)==c2 or r(0x108+0x20*i)==(c2&0xffffffff)]
print(f"  HPET GEN_CONF=0x{r(0x10):x} counter {'RUNNING' if c2!=c1 else 'STOPPED'} cmp_match={match or 'none'}")
sys.exit(2 if (cmd=='stop' and match) else 0)
PY
}
eth_off() { echo "[$(ts)] Ethernet off"; ETH_CHANGED=1; echo 1 > /sys/bus/pci/devices/$ETH/remove
  for i in $(seq 20); do [ "$(cat /sys/bus/pci/devices/$RP/power_state)" = D3cold ] && break; sleep 0.5; done; st $RP; }
eth_on() { echo "[$(ts)] Ethernet on"; echo on > /sys/bus/pci/devices/$RP/power/control
  for i in $(seq 20); do [ "$(cat /sys/bus/pci/devices/$RP/power_state)" = D0 ] && break; sleep 0.25; done; sleep 1
  for i in $(seq 5); do echo 1 > $BUS/rescan; sleep 1; [ -e /sys/bus/pci/devices/$ETH ] && break; done
  for i in $(seq 20); do [ -e /sys/bus/pci/devices/$ETH/driver ] && break; sleep 0.5; done
  echo auto > /sys/bus/pci/devices/$RP/power/control; st $ETH
  [ -e /sys/bus/pci/devices/$ETH/driver ] && ETH_CHANGED=0 || echo "  !!! Ethernet did not come back (reboot fixes it)"; }
restore() { trap '' INT TERM HUP; echo "[$(ts)] === RESTORE"
  [ "$HPET_CHANGED" = 1 ] && { hpet start && HPET_CHANGED=0; }
  [ "$ETH_CHANGED" = 1 ] && eth_on
  echo N > /sys/module/intel_pmc_core/parameters/warn_on_s0ix_failures; echo 0 > /sys/power/pm_debug_messages
  echo "[$(ts)] final: Ethernet=$( [ -e /sys/bus/pci/devices/$ETH/driver ] && echo ok || echo MISSING) wifi=$(cat /sys/class/net/wlp0s20f3/operstate) pm_debug=$(cat /sys/power/pm_debug_messages)"; }

if [ $NOFIX = 1 ]; then echo; echo "================ [$(ts)] LONG SLEEP TEST armed: NO FIXES (comparison; measuring only)"
else echo; echo "================ [$(ts)] LONG SLEEP TEST armed (SSDT16 v3 boot + Ethernet removed + HPET stopped)"; fi
grep -q 'Table Upgrade: override' <(journalctl -k -b --no-pager) && echo "  v3 table override active" || echo "  !!! v3 table override NOT active (normal boot): SSD slot will not power off"
[ -e /sys/bus/pci/devices/$ETH/driver ] || { echo "Ethernet missing at start, aborting"; exit 1; }
trap restore EXIT; trap 'exit 1' INT TERM HUP
echo Y > /sys/module/intel_pmc_core/parameters/warn_on_s0ix_failures; echo 1 > /sys/power/pm_debug_messages
if [ $NOFIX = 0 ]; then
  eth_off
  HPET_CHANGED=1; hpet stop; rc=$?; [ $rc = 1 ] && HPET_CHANGED=0; [ $rc = 2 ] && { echo "comparator match, undoing"; exit 1; }; [ $rc = 0 ] || exit 1
else hpet read; st $ETH; fi
ARMED=$(date +%s); S0=$(cat $SS/success); F0=$(cat $SS/fail); LAST=$S0
echo "[$(ts)] waiting for the lid-close sleep. $(snap)"
while :; do
  if [ $(cat $SS/success) -eq $S0 ]; then   # not slept yet: keep a fresh pre-sleep baseline (<= 5 s old when the sleep starts)
    B_T=$(date +%s); B_C=$(cat $B/charge_now); B_V=$(cat $B/voltage_now); B_HW=$(cat $SS/total_hw_sleep); B_SLP=$(cat $DBG/slp_s0_residency_usec); B_AC=$(ac); B_CAP=$(cat $B/capacity)
  fi
  sleep 5
  s=$(cat $SS/success); f=$(cat $SS/fail)
  [ $f -gt $F0 ] && { echo "[$(ts)] !!! a suspend attempt FAILED (fails=$f, last_failed_dev=$(cat $SS/last_failed_dev), step=$(cat $SS/last_failed_step))"; F0=$f; }
  if [ $s -gt $LAST ]; then
    echo "[$(ts)] woke up (#$((s-S0))) after $(( $(cat $SS/last_hw_sleep)/1000000 )) s of hardware sleep | wake irq=$(cat /sys/power/pm_wakeup_irq 2>/dev/null || echo ?) | $(snap)"
    echo "    $(hpet read | sed 's/^ *//') | Ethernet $( [ -e /sys/bus/pci/devices/$ETH ] && echo PRESENT || echo removed)"
    LAST=$s
  fi
  if [ $s -gt $S0 ] && [ "$(lid)" = open ]; then sleep 3; break; fi
  if [ $s -eq $S0 ] && [ "$(lid)" = open ] && [ $(( $(date +%s) - ARMED )) -gt 1800 ]; then echo "[$(ts)] no sleep within 30 min of arming, giving up"; exit 0; fi
done
T1=$(date +%s); C1=$(cat $B/charge_now); V1=$(cat $B/voltage_now); HW1=$(cat $SS/total_hw_sleep); SLP1=$(cat $DBG/slp_s0_residency_usec)
H=$(echo "($T1-$B_T)/3600" | bc -l)
echo; echo "================ [$(ts)] RESULT (lid opened)"
echo "  from $(date -d @$B_T '+%H:%M:%S') to $(date -d @$T1 '+%H:%M:%S') = $(printf '%.2f' $H) h | AC at sleep start=$B_AC (must be 0)"
echo "  battery: $B_CAP% -> $(cat $B/capacity)% | charge $B_C -> $C1 uAh = $(( (B_C-C1)/1000 )) mAh = $(echo "100*($B_C-$C1)/$(cat $B/charge_full)" | bc -l | xargs printf '%.1f')% of full"
echo "  drain: $(echo "100*($B_C-$C1)/$(cat $B/charge_full)/$H" | bc -l | xargs printf '%.2f') %/h | average $(echo "($B_C-$C1)/1000000*(($B_V+$V1)/2000000)/$H" | bc -l | xargs printf '%.2f') W   (gauge has 1 % steps: +-1 % total)"
echo "  deep sleep (S0ix, 64-bit slp_s0 counter): $(( (SLP1-B_SLP)/1000000 )) s of $(( T1-B_T )) s = $(echo "100*($SLP1-$B_SLP)/1000000/($T1-$B_T)" | bc -l | xargs printf '%.1f')%  (suspend_stats hw_sleep wraps at 4295 s: ignore it)"
echo "  wake-ups: $(( LAST-S0 )) (1 = only the final lid open)"
echo "  kernel sleep/wake events:"; journalctl -k --no-pager -o short --since "@$ARMED" | cut -c8- | grep -E 'PM: suspend entry|PM: suspend exit|Triggering wakeup|ACPI: PM: .*wakeup|did not enter|Wakeup pending|CPU did not' | grep -v 'PMC[01]:' | sed 's/^/    /' | head -60
sed 's/^/  /' $DBG/substate_residencies
journalctl -k --no-pager --since "@$ARMED" > "${OUT%.txt}_kernel.txt"
restore; trap - EXIT; echo "[$(ts)] DONE"
