#!/bin/bash
# Awake idle test. Run: sudo bash idle_test.sh [status]
# Phases (30 s each, user hands-off): normal | Ethernet off | + SSD LTR ignored | + HPET paused | restored.
# Every change is temporary and undone on exit, Ctrl-C or error. Wi-Fi is never touched. No sleep.
OUT=~/powershock/logs/20261223_claude_readonly/tests/idle_awake.txt
DBG=/sys/kernel/debug/pmc_core
ETH=0000:2c:00.0; RP=0000:00:1c.0; BUS=/sys/class/pci_bus/0000:2c
LTR_IDX=41   # PMC1:SOUTHPORT_E = SSD root port (raw 0x84808480 = 4096 ns)
ts() { date +%H:%M:%S; }
st() { local d=/sys/bus/pci/devices/$1; [ -e $d ] || { echo "  $1 absent"; return; }
       echo "  $1 $(cat $d/power_state) rt=$(cat $d/power/runtime_status) drv=$(basename "$(readlink $d/driver 2>/dev/null)")"; }
ltr() { grep -E "^$LTR_IDX\s" $DBG/ltr_show | awk '{print "  LTR " $2, $5, "ignore=" $NF}'; }
hpet() { python3 -I - "$1" <<'PY'
import mmap,os,sys
f=os.open('/dev/mem',os.O_RDWR|os.O_SYNC); m=mmap.mmap(f,4096,offset=0xFED00000); v=memoryview(m).cast('I')
r=lambda o:v[o//4]; r64=lambda o:r(o)|(r(o+4)<<32)
cmd=sys.argv[1]; g=r(0x10)
if cmd=='stop' and g!=1: print(f"  HPET GEN_CONF=0x{g:x}, expected 0x1: not touching"); sys.exit(1)
if cmd=='stop': v[0x10//4]=g&~1
if cmd=='start': v[0x10//4]=r(0x10)|1
c1=r64(0xF0); import time; time.sleep(0.05); c2=r64(0xF0)
n=((r(0x0)>>8)&0x1f)+1
match=[i for i in range(n) if r64(0x108+0x20*i) in (c2,) or (r(0x108+0x20*i)==(c2&0xffffffff))]
print(f"  HPET GEN_CONF=0x{r(0x10):x} counter {'RUNNING' if c2!=c1 else 'STOPPED'} cmp_match={match or 'none'}")
sys.exit(2 if (cmd=='stop' and match) else 0)
PY
}
sample() { echo "[$(ts)] --- $1 (30 s)"; st $RP; ltr
  local p0; p0=$(grep -o 'Package C10 : [0-9]*' $DBG/package_cstate_show | awk '{print $NF}')
  turbostat --quiet --Summary --show Busy%,Bzy_MHz,IRQ,Pkg%pc2,Pkg%pc6,Pkg%pc8,Pk%pc10,SYS%LPI,PkgWatt,CorWatt,GFXWatt --interval 30 --num_iterations 1 2>&1 | sed 's/^/  /'
  echo "  debugfs PC10 delta: $(( $(grep -o 'Package C10 : [0-9]*' $DBG/package_cstate_show | awk '{print $NF}') - p0 )) us"; }
eth_off() { echo "[$(ts)] Ethernet off"; echo 1 > /sys/bus/pci/devices/$ETH/remove; ETH_CHANGED=1
  for i in $(seq 20); do [ "$(cat /sys/bus/pci/devices/$RP/power_state)" = D3cold ] && break; sleep 0.5; done; st $RP; }
eth_on() { echo "[$(ts)] Ethernet on"; echo on > /sys/bus/pci/devices/$RP/power/control
  for i in $(seq 20); do [ "$(cat /sys/bus/pci/devices/$RP/power_state)" = D0 ] && break; sleep 0.25; done; sleep 1
  for i in $(seq 5); do echo 1 > $BUS/rescan; sleep 1; [ -e /sys/bus/pci/devices/$ETH ] && break; done
  for i in $(seq 20); do [ -e /sys/bus/pci/devices/$ETH/driver ] && break; sleep 0.5; done
  echo auto > /sys/bus/pci/devices/$RP/power/control; st $RP; st $ETH
  [ -e /sys/bus/pci/devices/$ETH/driver ] && ETH_CHANGED=0 || echo "  !!! Ethernet did not come back (reboot fixes it; Wi-Fi unaffected)"; }
restore() { trap '' INT TERM HUP; echo "[$(ts)] === RESTORE"
  [ "$HPET_CHANGED" = 1 ] && { hpet start && HPET_CHANGED=0; }
  [ "$LTR_CHANGED" = 1 ] && { echo $LTR_IDX > $DBG/ltr_restore; LTR_CHANGED=0; ltr; }
  [ "$ETH_CHANGED" = 1 ] && eth_on; }

if [ "$1" = status ]; then st $RP; st $ETH; ltr; hpet read; exit; fi
exec > >(trap '' INT TERM HUP; exec tee "$OUT") 2>&1; trap '' PIPE
echo "[$(ts)] Awake idle test. Hands off now. Starting in 15 s."
st $RP; st $ETH; ltr; hpet read || exit 1
[ -e /sys/bus/pci/devices/$ETH/driver ] && [ "$(cat /sys/bus/pci/devices/$RP/power/control)" = auto ] || { echo "unexpected start state, aborting"; exit 1; }
grep -qE "^$LTR_IDX\s+PMC1:SOUTHPORT_E" $DBG/ltr_show || { echo "LTR index $LTR_IDX is not SOUTHPORT_E, aborting"; exit 1; }
trap restore EXIT; trap 'exit 1' INT TERM HUP
sleep 15
sample "1 normal"
eth_off;                                                      sample "2 Ethernet off"
echo "[$(ts)] SSD LTR ignore"; LTR_CHANGED=1; echo $LTR_IDX > $DBG/ltr_ignore; ltr; sample "3 + SSD LTR ignored"
echo "[$(ts)] HPET pause"; HPET_CHANGED=1; hpet stop; rc=$?; [ $rc = 1 ] && HPET_CHANGED=0; [ $rc = 2 ] && { echo "comparator match, undoing"; exit 1; }
                                                              sample "4 + HPET paused"
restore; trap - EXIT
sample "5 normal again"
echo "[$(ts)] === FINAL STATE"; st $RP; st $ETH; ltr; hpet read; ip -br link show wlp0s20f3; ip -br link show enp44s0
echo "[$(ts)] DONE"
