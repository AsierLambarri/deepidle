#!/bin/bash
# Fan check. Run: sudo bash fan_test.sh [status]
# Switches the fan thermal zone (zone1, acpitz) from user_space to the kernel's default step_wise for 120 s,
# watches ACPI fan levels + real fan rpm, then puts back the exact policy and fan levels. No sleep, no network.
OUT=~/powershock/logs/20261223_claude_readonly/tests/fan_test.txt
Z=/sys/class/thermal/thermal_zone1; FANS="4 5 6 7 8"
HW_RPM=$(grep -l qc71_laptop.hwmon.fan /sys/class/hwmon/hwmon*/name | xargs dirname)
HW_PWM=$(grep -l qc71_laptop.hwmon.pwm /sys/class/hwmon/hwmon*/name | xargs dirname)
ts() { date +%H:%M:%S; }
line() { local s="[$(ts)] $(cat $Z/policy) temp=$(( $(cat $Z/temp)/1000 ))C cpu=$(( $(cat /sys/class/thermal/thermal_zone6/temp)/1000 ))C levels"
  for c in $FANS; do s+=" cd$c=$(cat /sys/class/thermal/cooling_device$c/cur_state)"; done
  echo "$s  rpm=$(cat $HW_RPM/fan1_input)/$(cat $HW_RPM/fan2_input) pwm=$(cat $HW_PWM/pwm1)/$(cat $HW_PWM/pwm2)"; }
[ "$(cat $Z/type)" = acpitz ] && [ -e /sys/class/thermal/thermal_zone6 ] || { echo "unexpected zones, aborting"; exit 1; }
if [ "$1" = status ]; then line; exit; fi
exec > >(trap '' INT TERM HUP; exec tee "$OUT") 2>&1; trap '' PIPE
P0=$(cat $Z/policy); declare -A L0; for c in $FANS; do L0[$c]=$(cat /sys/class/thermal/cooling_device$c/cur_state); done
[ "$P0" = user_space ] || { echo "policy is $P0, not user_space: aborting"; exit 1; }
restore() { trap '' INT TERM HUP; echo "[$(ts)] === RESTORE policy=$P0 and original fan levels"
  echo $P0 > $Z/policy
  for c in $FANS; do [ "$(cat /sys/class/thermal/cooling_device$c/cur_state)" = "${L0[$c]}" ] || echo ${L0[$c]} > /sys/class/thermal/cooling_device$c/cur_state; done
  line; }
echo "[$(ts)] start (original state):"; line
trap restore EXIT; trap 'exit 1' INT TERM HUP
echo step_wise > $Z/policy; echo "[$(ts)] switched to step_wise"
for i in $(seq 12); do sleep 10; line; done
restore; trap - EXIT
sleep 10; echo "[$(ts)] 10 s after restore:"; line
echo "[$(ts)] DONE"
