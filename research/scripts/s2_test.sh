#!/bin/bash
# Step 2 test, to run in the "ACPI TEST" boot. Run: sudo bash s2_test.sh verify|sleep
#  verify: read-only - is the patched SSD table active?
#  sleep : Ethernet off + HPET paused + one 20 s s2idle, record S0ix + SSD power state, restore everything.
OUT=~/powershock/logs/20261223_claude_readonly/tests/S2boot_sleep.txt
DBG=/sys/kernel/debug/pmc_core; ETH=0000:2c:00.0; RP=0000:00:1c.0; BUS=/sys/class/pci_bus/0000:2c; NV=0000:01:00.0
ts() { date +%H:%M:%S; }
st() { local d=/sys/bus/pci/devices/$1; [ -e $d ] || { echo "  $1 absent"; return; }
       echo "  $1 $(cat $d/power_state) rt=$(cat $d/power/runtime_status) drv=$(basename "$(readlink $d/driver 2>/dev/null)")"; }
verify() { echo "--- boot entry: $(grep -o 'BOOT_IMAGE=[^ ]*' /proc/cmdline)  initrd override messages:"
  journalctl -k -b --no-pager | grep -iE 'table upgrade|ACPI: SSDT.*ArlH_Rvp|override' | sed 's/^/  /'
  python3 -I - <<'PY'
import glob
for f in sorted(glob.glob('/sys/firmware/acpi/tables/SSDT*')):
    d=open(f,'rb').read()
    if d[16:24]==b'ArlH_Rvp':
        m=16849; b=d[m+7:m+9].hex(' ')
        print(f"  live {f.split('/')[-1]} oemrev=0x{int.from_bytes(d[24:28],'little'):x} _S0W start bytes={b} ->",
              "PATCHED (Noop Noop)" if b=='a3 a3' else "ORIGINAL (Return Zero)")
PY
}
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
  echo auto > /sys/bus/pci/devices/$RP/power/control; st $RP; st $ETH
  [ -e /sys/bus/pci/devices/$ETH/driver ] && ETH_CHANGED=0 || echo "  !!! Ethernet did not come back (reboot fixes it)"; }
nverr() { echo "  SSD err regs: $(setpci -s $NV ECAP_AER+0x4.L)/$(setpci -s $NV ECAP_AER+0x10.L) devsta=$(setpci -s $NV CAP_EXP+0xa.w)"; }
counters() { echo "  slp_s0_us=$(cat $DBG/slp_s0_residency_usec) last_hw_sleep=$(cat /sys/power/suspend_stats/last_hw_sleep 2>/dev/null)"
  grep -E 'Package C(8|10)' $DBG/package_cstate_show | tr '\n' ' ' | sed 's/^/  /'; echo; sed 's/^/  /' $DBG/substate_residencies; }
unmet() { awk -F'|' 'NR>1 && $2 ~ /Required/ && $5 !~ /Yes/ {gsub(/ +/," ",$1); print "   " $1}' "$1"; }
restore() { trap '' INT TERM HUP; echo "[$(ts)] === RESTORE"
  [ "$HPET_CHANGED" = 1 ] && { hpet start && HPET_CHANGED=0; }
  [ "$ETH_CHANGED" = 1 ] && eth_on
  echo N > /sys/module/intel_pmc_core/parameters/warn_on_s0ix_failures; echo 0 > /sys/power/pm_debug_messages
  echo 'func pci_pm_suspend_noirq -p' > /sys/kernel/debug/dynamic_debug/control
  echo 'file drivers/acpi/device_pm.c -p' > /sys/kernel/debug/dynamic_debug/control; echo 'file drivers/acpi/power.c -p' > /sys/kernel/debug/dynamic_debug/control
  echo "  warn=$(cat /sys/module/intel_pmc_core/parameters/warn_on_s0ix_failures) pm_debug=$(cat /sys/power/pm_debug_messages)"; }

case "$1" in
verify) verify; st $NV; st 0000:00:06.0; st $RP; st $ETH; hpet read; exit ;;
sleep) ;;
sleepdbg) DBGACPI=1; OUT=${OUT%.txt}_dbg.txt ;;
*) echo "usage: $0 verify|sleep"; exit 1 ;;
esac
exec > >(trap '' INT TERM HUP; exec tee "$OUT") 2>&1; trap '' PIPE
echo "[$(ts)] Step 2 sleep test"; verify
[ -e /sys/bus/pci/devices/$ETH/driver ] && [ "$(cat /sys/bus/pci/devices/$RP/power/control)" = auto ] || { echo "unexpected Ethernet state, aborting"; exit 1; }
trap restore EXIT; trap 'exit 1' INT TERM HUP
echo Y > /sys/module/intel_pmc_core/parameters/warn_on_s0ix_failures; echo 1 > /sys/power/pm_debug_messages
echo 'func pci_pm_suspend_noirq +p' > /sys/kernel/debug/dynamic_debug/control
[ "$DBGACPI" = 1 ] && { echo 'file drivers/acpi/device_pm.c +p' > /sys/kernel/debug/dynamic_debug/control; echo 'file drivers/acpi/power.c +p' > /sys/kernel/debug/dynamic_debug/control; echo '  ACPI power debug messages ON'; }
eth_off
echo "[$(ts)] HPET pause"; HPET_CHANGED=1; hpet stop; rc=$?; [ $rc = 1 ] && HPET_CHANGED=0; [ $rc = 2 ] && { echo "comparator match, undoing"; exit 1; }
[ $rc = 0 ] || exit 1
st $NV; st 0000:00:06.0; nverr
echo "--- before:"; counters; cp $DBG/substate_requirements /tmp/s2_req_before.txt
T0=$(date '+%Y-%m-%d %H:%M:%S'); sync
echo "[$(ts)] === 20 s suspend-to-idle"; rtcwake -m freeze -s 20; echo "  rtcwake exit=$?"
cp $DBG/substate_requirements ${OUT%.txt}_req_after.txt
echo "--- after:"; counters; nverr
echo "--- kernel (power states, S0ix verdict):"
journalctl -k --since "$T0" --no-pager -o short | cut -c17- | grep -E 'Suspend power state|PCI PM: Skipped|did not enter|Timekeeping suspended|Triggering wakeup|nvme|error|fail' | grep -v 'PMC[01]:' | sed 's/^/  /' | head -40
journalctl -k --since "$T0" --no-pager > ${OUT%.txt}_kernel.txt
[ "$DBGACPI" = 1 ] && { echo "--- ACPI power messages for the SSD slot (RP11 / PXSX / PXP_):"; grep -E 'RP11' ${OUT%.txt}_kernel.txt | grep -vE 'Power resource is|list is' | cut -c17- | sed 's/^/  /' | head -40; }
echo "--- S0i2.0 requirements NOT met at last PC10 entry:"; unmet ${OUT%.txt}_req_after.txt
dd if=/dev/nvme0n1 of=/dev/null bs=4k count=1 iflag=direct status=none && echo "  nvme direct read ok"
restore; trap - EXIT
echo "[$(ts)] === FINAL STATE"; st $NV; st $RP; st $ETH; hpet read; ip -br link show wlp0s20f3
echo "[$(ts)] DONE"
