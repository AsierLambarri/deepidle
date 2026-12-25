#!/bin/bash
# Ethernet link power saving (ASPM L1 + L1.1 + L1.2) test. Temporary: 'restore' or a reboot undoes it.
#   sudo bash eth_aspm_test.sh part1   : SSD LTR ignored; screen off: 15 s Ethernet as is (ASPM off), then ASPM ON, 25 s. Leaves ASPM ON + LTR ignored for part 2.
#   sudo bash eth_aspm_test.sh part2   : (cable plugged) 25 s screen off idle with cable; ping + download with ASPM ON; ASPM OFF; ping + download again; restore all.
#   sudo bash eth_aspm_test.sh restore : put everything back. status: read-only.
OUT=~/powershock/logs/20261223_claude_readonly/tests/eth_aspm_test.txt
DBG=/sys/kernel/debug/pmc_core; ETH=0000:2c:00.0; RP=0000:00:1c.0; LTR_IDX=41; IF=enp44s0; POL=/sys/module/pcie_aspm/parameters/policy
U=user; UENV="XDG_RUNTIME_DIR=/run/user/1001 WAYLAND_DISPLAY=wayland-1 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1001/bus"
ts() { date +%H:%M:%S; }
screen() { sudo -u $U env $UENV kscreen-doctor --dpms $1 >/dev/null 2>&1; }
lnk() { for d in 00:1c.0 2c:00.0; do echo "  $d $(lspci -vv -s $d | grep -E 'LnkCtl:|L1SubCtl1:' | sed 's/\t//g' | sed 's/; RCB.*//' | tr '\n' ' ')"; done
  echo "  sysfs link: $(for f in /sys/bus/pci/devices/$ETH/link/*; do printf "%s=%s " ${f##*/} $(cat $f); done)| policy: $(cat $POL)"; }
eth() { echo "  Ethernet: $(cat /sys/class/net/$IF/operstate) $(cat /sys/class/net/$IF/speed 2>/dev/null)Mb | errors rx/tx: $(cat /sys/class/net/$IF/statistics/rx_errors)/$(cat /sys/class/net/$IF/statistics/tx_errors) dropped rx/tx: $(cat /sys/class/net/$IF/statistics/rx_dropped)/$(cat /sys/class/net/$IF/statistics/tx_dropped)"; }
measure() { echo "[$(ts)] --- $1 (${2} s, screen off)"
  turbostat --quiet --Summary --show Busy%,Pkg%pc2,Pkg%pc6,Pkg%pc8,Pk%pc10,PkgWatt --interval $2 --num_iterations 1 2>&1 | sed 's/^/  /' &
  local tp=$! n=0 s=0; for i in $(seq $(( $2/2 - 1 ))); do c=$(cat /sys/class/power_supply/BAT0/current_now); v=$(cat /sys/class/power_supply/BAT0/voltage_now); s=$((s + c/1000*v/1000)); n=$((n+1)); sleep 2; done; wait $tp
  [ "$(cat /sys/class/power_supply/AC*/online)" = 0 ] && echo "  laptop $(( s/n/1000000 )).$(( (s/n%1000000)/100000 )) W avg" || echo "  laptop W n/a (charger)"; }
aspm_on() { echo "[$(ts)] Ethernet link power saving ON"
  for f in clkpm l1_aspm l1_1_aspm l1_2_aspm l1_1_pcipm l1_2_pcipm; do echo 1 > /sys/bus/pci/devices/$ETH/link/$f 2>/dev/null; done
  if lspci -vv -s 2c:00.0 | grep -q 'ASPM L1 Enabled'; then echo "  method: per-link sysfs"; echo sysfs > /run/eth_aspm_method
  else echo "  per-link sysfs had no effect -> global policy powersupersave"; echo $(cat $POL | grep -o '\[[a-z]*\]' | tr -d '[]') > /run/eth_aspm_oldpol; echo powersupersave > $POL; echo policy > /run/eth_aspm_method; fi
  sleep 1; lnk; }
aspm_off() { echo "[$(ts)] Ethernet link power saving OFF (original)"
  if [ "$(cat /run/eth_aspm_method 2>/dev/null)" = policy ]; then echo "$(cat /run/eth_aspm_oldpol 2>/dev/null || echo default)" > $POL
  else for f in l1_2_pcipm l1_1_pcipm l1_2_aspm l1_1_aspm l1_aspm clkpm; do echo 0 > /sys/bus/pci/devices/$ETH/link/$f 2>/dev/null; done; fi
  rm -f /run/eth_aspm_method /run/eth_aspm_oldpol; sleep 1; lnk; }
ltr_off() { grep -qE "^$LTR_IDX\s+PMC1:SOUTHPORT_E.*LTR_IGNORE: 1" $DBG/ltr_show && echo $LTR_IDX > $DBG/ltr_restore; }
nettest() { local gw=$(ip route show default dev $IF 2>/dev/null | awk '{print $3; exit}')
  [ -n "$gw" ] || { echo "  no default route on $IF (cable not connected or no DHCP)"; return; }
  echo "  ping gateway $gw over Ethernet (40 x every 0.25 s): $(ping -I $IF -c 40 -i 0.25 -q $gw 2>&1 | grep -E 'loss|rtt' | tr '\n' ' ')"
  echo "  download over Ethernet (15 s): $(curl -s -o /dev/null --interface $IF --max-time 15 -w '%{speed_download}' 'https://speed.cloudflare.com/__down?bytes=200000000' | awk '{printf "%.1f MB/s", $1/1000000}')"; eth; }
case "$1" in
status) lnk; eth; grep -E "^$LTR_IDX\s" $DBG/ltr_show | awk '{print "  SSD LTR ignore=" $NF}'; exit ;;
restore) exec > >(tee -a "$OUT") 2>&1; echo "[$(ts)] === RESTORE"; screen on; [ -e /run/eth_aspm_method ] && aspm_off; ltr_off; eth; grep -E "^$LTR_IDX\s" $DBG/ltr_show | awk '{print "  SSD LTR ignore=" $NF}'; exit ;;
part1)
  exec > >(trap '' INT TERM HUP; exec tee -a "$OUT") 2>&1; trap '' PIPE
  echo; echo "================ [$(ts)] Ethernet ASPM test part 1 (AC=$(cat /sys/class/power_supply/AC*/online))"
  [ -e /sys/bus/pci/devices/$ETH/driver ] && grep -qE "^$LTR_IDX\s+PMC1:SOUTHPORT_E.*LTR_IGNORE: 0" $DBG/ltr_show && [ ! -e /run/eth_aspm_method ] || { echo "unexpected state, aborting"; exit 1; }
  trap 'screen on; [ -e /run/eth_aspm_method ] && aspm_off; ltr_off; echo "[$(ts)] aborted: all restored"' EXIT; trap 'exit 1' INT TERM HUP
  lnk; eth; echo $LTR_IDX > $DBG/ltr_ignore; echo "[$(ts)] SSD LTR ignored"; sleep 3
  screen off; sleep 2
  measure "A: Ethernet present, link power saving OFF (as now)" 15
  aspm_on
  measure "B: Ethernet present, link power saving ON" 25
  screen on; trap - EXIT; eth; echo "[$(ts)] part 1 done; link power saving and SSD LTR ignore LEFT ON for part 2" ;;
part2)
  exec > >(trap '' INT TERM HUP; exec tee -a "$OUT") 2>&1; trap '' PIPE
  echo; echo "================ [$(ts)] Ethernet ASPM test part 2"
  [ -e /run/eth_aspm_method ] || { echo "part 1 state missing (link power saving not on), aborting"; exit 1; }
  trap 'screen on; [ -e /run/eth_aspm_method ] && aspm_off; ltr_off; echo "[$(ts)] aborted: all restored"' EXIT; trap 'exit 1' INT TERM HUP
  for i in $(seq 15); do [ "$(cat /sys/class/net/$IF/operstate)" = up ] && break; sleep 1; done; eth; lnk
  screen off; sleep 2
  measure "C: cable plugged, idle, link power saving ON" 25
  screen on
  echo "[$(ts)] network test with link power saving ON"; nettest
  echo "  kernel messages so far: $(journalctl -k --since '-6min' --no-pager | grep -ciE 'stmmac|motorcomm|enp44s0.*(timeout|error)|AER|pcieport.*error')"
  aspm_off
  echo "[$(ts)] network test with link power saving OFF (comparison)"; nettest
  ltr_off; trap - EXIT
  echo "  Ethernet/PCIe kernel messages during the test:"; journalctl -k --since '-8min' --no-pager -o short | cut -c8- | grep -iE 'stmmac|motorcomm|enp44s0|AER|pcieport' | tail -8 | sed 's/^/    /'
  echo "[$(ts)] part 2 done, all restored"; grep -E "^$LTR_IDX\s" $DBG/ltr_show | awk '{print "  SSD LTR ignore=" $NF}' ;;
*) echo "usage: $0 part1|part2|restore|status" ;;
esac
