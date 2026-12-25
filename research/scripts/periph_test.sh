#!/bin/bash
# Charger + peripherals test (24 Dec), v3 test boot. One step per call; appends to tests/periph_test.txt. Everything restored after each step.
#   sudo bash periph_test.sh awake "<label>" [keepeth] : SSD LTR ignored (+ Ethernet removed unless keepeth), 10 s settle, 40 s SCREEN OFF measured
#   sudo bash periph_test.sh sleep "<label>" [secs]    : Ethernet removed + HPET paused + one s2idle sleep (default 20 s); shows S0ix and what woke it
#   sudo bash periph_test.sh status                     : read-only
OUT=~/powershock/logs/20261223_claude_readonly/tests/periph_test.txt
DBG=/sys/kernel/debug/pmc_core; ETH=0000:2c:00.0; RP=0000:00:1c.0; BUS=/sys/class/pci_bus/0000:2c; LTR_IDX=41
U=user; UENV="XDG_RUNTIME_DIR=/run/user/1001 WAYLAND_DISPLAY=wayland-1 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1001/bus"
ts() { date +%H:%M:%S; }
st() { local d=/sys/bus/pci/devices/$1; [ -e $d ] || { echo "  $1 absent"; return; }; echo "  $1 $(cat $d/power_state) rt=$(cat $d/power/runtime_status) drv=$(basename "$(readlink $d/driver 2>/dev/null)")"; }
screen() { sudo -u $U env $UENV kscreen-doctor --dpms $1 >/dev/null 2>&1; }
ac() { cat /sys/class/power_supply/AC*/online; }
usbs() { for d in /sys/bus/usb/devices/[0-9]-[0-9]*; do [ -e $d/idVendor ] || continue
  printf "    %-5s %s:%s %-22s ctl=%-4s %-9s wake=%s\n" ${d##*/} $(cat $d/idVendor) $(cat $d/idProduct) "$(cut -c1-22 $d/product 2>/dev/null)" $(cat $d/power/control) $(cat $d/power/runtime_status) "$(cat $d/power/wakeup 2>/dev/null)"; done; }
context() { echo "  AC=$(ac) battery=$(cat /sys/class/power_supply/BAT0/capacity)% $(cat /sys/class/power_supply/BAT0/status) | tuned=$(tuned-adm active 2>/dev/null | awk '{print $NF}') EPP=$(cat /sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference) no_turbo=$(cat /sys/devices/system/cpu/intel_pstate/no_turbo)"
  echo "  Ethernet: $( [ -e /sys/class/net/enp44s0 ] && echo "$(cat /sys/class/net/enp44s0/operstate) $(cat /sys/class/net/enp44s0/speed 2>/dev/null)Mb" || echo removed) | xHCI 14.0=$(cat /sys/bus/pci/devices/0000:00:14.0/power/runtime_status) TBT-xHCI 0d.0=$(cat /sys/bus/pci/devices/0000:00:0d.0/power/runtime_status) | mounted: $(grep -o '^/dev/sd[a-z0-9]* [^ ]*' /proc/mounts | tr '\n' ' ')"
  echo "  audio: controller 1f.3=$(cat /sys/bus/pci/devices/0000:00:1f.3/power/runtime_status) codecs=$(for c in /sys/bus/hdaudio/devices/*; do printf "%s " $(cat $c/power/runtime_status); done)| headphone jack: $(amixer -c 0 cget iface=CARD,name='Headphone Jack' 2>/dev/null | grep -o ': values=.*' | cut -c3-)"
  echo "  USB devices:"; usbs; }
irqsnap() { awk 'NR>1{s=0; for(i=2;i<=NF;i++){ if($i ~ /^[0-9]+$/) s+=$i; else break }; k=$1; sub(":","",k); d=""; for(j=i;j<=NF;j++) d=d" "$j; gsub(/ +/,"_",d); print k, s, substr(d,1,45)}' /proc/interrupts; }
batw() { [ "$(ac)" = 1 ] && { echo "  laptop watts: n/a (on charger, battery is charging)"; return; }
  local n=0 s=0; for i in $(seq 18); do c=$(cat /sys/class/power_supply/BAT0/current_now); v=$(cat /sys/class/power_supply/BAT0/voltage_now)
  s=$((s + c/1000 * v/1000)); n=$((n+1)); sleep 2; done; echo "  battery (whole laptop): $(( s / n / 1000000 )).$(( (s / n % 1000000) / 100000 )) W avg"; }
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
restore() { trap '' INT TERM HUP; echo "[$(ts)] restore"
  [ "$SCREEN_CHANGED" = 1 ] && { screen on; SCREEN_CHANGED=0; }
  [ "$HPET_CHANGED" = 1 ] && { hpet start && HPET_CHANGED=0; }
  [ "$LTR_CHANGED" = 1 ] && { echo $LTR_IDX > $DBG/ltr_restore; LTR_CHANGED=0; }
  [ "$ETH_CHANGED" = 1 ] && eth_on
  [ "$PMDBG" = 1 ] && { echo N > /sys/module/intel_pmc_core/parameters/warn_on_s0ix_failures; echo 0 > /sys/power/pm_debug_messages; PMDBG=0; }
  echo "  final: LTR41 ignore=$(grep -E "^$LTR_IDX\s" $DBG/ltr_show | awk '{print $NF}') eth=$( [ -e /sys/bus/pci/devices/$ETH/driver ] && echo ok || echo MISSING) wifi=$(cat /sys/class/net/wlp0s20f3/operstate)"; }
precheck() { [ -e /sys/bus/pci/devices/$ETH/driver ] && grep -qE "^$LTR_IDX\s+PMC1:SOUTHPORT_E.*LTR_IGNORE: 0" $DBG/ltr_show || { echo "unexpected state (Ethernet missing or LTR already ignored), aborting"; exit 1; }; }

MODE=$1; LABEL=$2
if [ "$MODE" = status ]; then context; st $RP; st $ETH; grep -E "^$LTR_IDX\s" $DBG/ltr_show | awk '{print "  LTR41 ignore=" $NF}'; hpet read; exit; fi
[ "$MODE" = awake ] || [ "$MODE" = sleep ] || { echo "usage: $0 awake|sleep|status <label>"; exit 1; }
exec > >(trap '' INT TERM HUP; exec tee -a "$OUT") 2>&1; trap '' PIPE
echo; echo "================ [$(ts)] $MODE: $LABEL"
precheck; trap restore EXIT; trap 'exit 1' INT TERM HUP

if [ "$MODE" = awake ]; then
  KEEP=$3; LTR_CHANGED=1; echo $LTR_IDX > $DBG/ltr_ignore; echo "  SSD LTR ignored"
  [ "$KEEP" = keepeth ] && echo "  Ethernet kept ON (cable test)" || eth_off
  context; sleep 10
  echo "[$(ts)] screen off, measuring 40 s"; SCREEN_CHANGED=1; screen off; sleep 2
  irqsnap > /tmp/pt_irq0; S0=$(cat $DBG/slp_s0_residency_usec)
  batw > /tmp/pt_bat & BP=$!
  turbostat --quiet --Summary --show Busy%,Pkg%pc2,Pkg%pc6,Pkg%pc8,Pk%pc10,PkgWatt,CorWatt --interval 40 --num_iterations 1 2>&1 | sed 's/^/  /'
  wait $BP; cat /tmp/pt_bat; irqsnap > /tmp/pt_irq1; S1=$(cat $DBG/slp_s0_residency_usec)
  echo "  S0ix while awake: $(( (S1-S0)/1000 )) ms of 40 s"
  echo "  wake-ups/s (>=1): $(join /tmp/pt_irq0 /tmp/pt_irq1 2>/dev/null | awk '{d=($4-$2)/40; if (d>=1) printf "%s(%s)=%.1f  ", $1, substr($3,1,28), d}')"
  echo "  devices asking for short wake-up latency (LTR < 1 ms, not ignored):"
  grep -vE 'RAW: 0x0 ' $DBG/ltr_show | grep -E 'LTR_IGNORE: 0' | grep -vE 'CURRENT_PLATFORM|AGGREGATED|ME |IOE_PMC' | awk '{ns=$7; if (ns>0 && ns<1000000) print "    " $2, ns " ns"}'
  echo "  audio at end of window: 1f.3=$(cat /sys/bus/pci/devices/0000:00:1f.3/power/runtime_status) codecs=$(for c in /sys/bus/hdaudio/devices/*; do printf "%s " $(cat $c/power/runtime_status); done)"
  echo "  USB at end of window:"; usbs
  screen on; SCREEN_CHANGED=0
else
  SECS=${3:-20}; PMDBG=1; echo Y > /sys/module/intel_pmc_core/parameters/warn_on_s0ix_failures; echo 1 > /sys/power/pm_debug_messages
  context; eth_off
  echo "[$(ts)] HPET pause"; HPET_CHANGED=1; hpet stop; rc=$?; [ $rc = 1 ] && HPET_CHANGED=0; [ $rc = 2 ] && { echo "comparator match, undoing"; exit 1; }; [ $rc = 0 ] || exit 1
  S0=$(cat $DBG/slp_s0_residency_usec); T0=$(date '+%Y-%m-%d %H:%M:%S'); sync
  echo "[$(ts)] === ${SECS} s sleep"; A=$(date +%s.%N); rtcwake -m freeze -s $SECS >/dev/null; B=$(date +%s.%N)
  S1=$(cat $DBG/slp_s0_residency_usec); SL=$(echo "$B - $A" | bc | xargs printf "%.1f")
  echo "  slept ${SL} s (asked ${SECS} s) | S0ix $(( (S1-S0)/1000 )) ms = $(echo "100*($S1-$S0)/1000000/$SL" | bc -l | xargs printf "%.0f")% | wake irq: $(cat /sys/power/pm_wakeup_irq 2>/dev/null || echo none)"
  sed 's/^/  /' $DBG/substate_residencies | head -12
  echo "  why it woke / S0ix messages:"; journalctl -k --since "$T0" --no-pager -o short | cut -c17- | grep -E 'Triggering wakeup|Wakeup pending|wakeup|did not enter|CPU did not' | grep -v 'PMC[01]:' | sed 's/^/    /' | head -8
  echo "  S0i2.0 requirements NOT met at last PC10 entry:"; awk -F'|' 'NR>1 && $2 ~ /Required/ && $5 !~ /Yes/ {gsub(/ +/," ",$1); print "    " $1}' $DBG/substate_requirements | head -12
  journalctl -k --since "$T0" --no-pager > "${OUT%.txt}_sleep_$(date +%H%M%S)_kernel.txt"
  echo "  after resume:"; context
fi
restore; trap - EXIT; echo "[$(ts)] step done"
