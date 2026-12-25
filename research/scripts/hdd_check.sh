#!/bin/bash
# Read-only: does an idle USB hard drive power down by itself? Samples every 5 s. Run: sudo bash hdd_check.sh [seconds]
# Never sends commands to the drive (no hdparm/smartctl), only reads sysfs counters.
OUT=~/powershock/logs/20261223_claude_readonly/tests/hdd_check.txt; DUR=${1:-390}
exec > >(tee "$OUT") 2>&1
T0=$(date +%s); echo "start $(date '+%F %T') (t=0), ${DUR}s, AC=$(cat /sys/class/power_supply/AC*/online), usbcore autosuspend=$(cat /sys/module/usbcore/parameters/autosuspend)s"
rt() { cut -c1-4 /sys/bus/pci/devices/0000:$1/power/runtime_status; }
SHOWN=0; PIO=""
echo "    t | battery | audio | xHCI 14.0/0d.0 | USB drive        | SCSI disk        | mounted | disk I/O last 5 s"
while :; do
  sleep 5; t=$(( $(date +%s) - T0 ))
  w=$(echo "scale=1; $(cat /sys/class/power_supply/BAT0/current_now)*$(cat /sys/class/power_supply/BAT0/voltage_now)/10^12" | bc)
  U=""; for d in /sys/bus/usb/devices/[0-9]-[0-9]*; do [ -e $d/idVendor ] || continue; case ${d##*/} in 3-10|3-3|3-5|4-2) ;; *) U=$d;; esac; done
  B=$(ls -d /sys/block/sd* 2>/dev/null | head -1)
  if [ -n "$U" ]; then us="$(cut -c1-4 $U/power/runtime_status) ctl=$(cat $U/power/control)"; else us="-"; fi
  if [ -n "$B" ]; then sc="$(cut -c1-4 $B/device/power/runtime_status 2>/dev/null) ctl=$(cat $B/device/power/control 2>/dev/null)"
     IO=$(awk '{print $1+$5, $9}' $B/stat); io="-"; [ -n "$PIO" ] && io="$(( ${IO% *} - ${PIO% *} )) ops, in-flight ${IO#* }"; PIO=$IO
     mnt=$(grep -c "^/dev/${B##*/}" /proc/mounts)
  else sc="-"; mnt="-"; io="-"; PIO=""; fi
  printf "%5s | %5s W | %-5s | %s/%s      | %-16s | %-16s | %-7s | %s\n" $t $w "$(cut -c1-4 /sys/bus/pci/devices/0000:00:1f.3/power/runtime_status)" "$(rt 00:14.0)" "$(rt 00:0d.0)" "$us" "$sc" "$mnt" "$io"
  if [ $SHOWN = 0 ] && [ -n "$U" ] && [ -n "$B" ]; then SHOWN=1
    echo "      >> drive settings: USB ${U##*/} $(cat $U/idVendor):$(cat $U/idProduct) $(cat $U/product) ctl=$(cat $U/power/control) autosuspend_delay=$(cat $U/power/autosuspend_delay_ms)ms wakeup=$(cat $U/power/wakeup 2>/dev/null)"
    echo "      >> SCSI ${B##*/}: ctl=$(cat $B/device/power/control) autosuspend_delay=$(cat $B/device/power/autosuspend_delay_ms 2>/dev/null)ms; USB interface drivers: $(ls -d $U/*:*/driver 2>/dev/null | xargs -r -n1 readlink | xargs -r -n1 basename | sort -u | tr '\n' ' ')"; fi
  [ $t -ge $DUR ] && break
done
echo; echo "kernel messages during the run:"; journalctl -k --no-pager -o short-precise --since "@$T0" | cut -c1-160
echo; echo "mounts of sd*:"; grep '^/dev/sd' /proc/mounts || echo none
