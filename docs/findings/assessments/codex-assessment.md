# Slimbook Executive 14 · independent power audit · 23 December 2026

**Start with a quiet idle measurement and the firmware package sleep limit. Leave the Ethernet link settings and SSD sleep policy alone.** The computer really did record zero deep package sleep. The evidence does not establish exactly two blockers, 3.5 recoverable watts, or a safe wake-on-plug fix.

I reviewed POWER_NOTES.md, DICTIONARY.md, both calibration JSON files, the three video summaries, all six snapshots, 2,700 CSV rows and their JSON samples, the two diagnostics documents and both Python tools. I also checked live device paths, settings and the installed driver binaries read-only. No settings changed. The Bash examples passed syntax checks. I smoke-tested the capture code with one unprivileged sample. The full privileged capture, device trials and wake checks remain untested. The six snapshots and running machine say **7.3.10-300.fc45.x86_64**, one update newer than the initial notes. The historical tests used balanced-battery, EC 2, turbo allowed, 2880×1800 at 60 Hz. Keep those fixed.

## 1 · What the battery data supports

Watts (W) measure the rate of energy use. Watt-hours (Wh) measure energy. These are battery-terminal estimates, not readings from a wall outlet. I multiplied each measured voltage by current, averaged the products and separately integrated between adjacent timestamps. All runs had 900 discharging samples at two-second spacing and no AC samples.

| Brightness | Mean W | W if subtracting 0.05658 | Wh between samples | Charge gauge W | Package W | Battery minus package W |
|---|---:|---:|---:|---:|---:|---:|
| 30% | 12.2518 | 12.1952 | 6.1191 | 12.30 | 5.3908 | 6.8610 |
| 65% | 13.3083 | 13.2517 | 6.6467 | 14.09 | 5.3482 | 7.9601 |
| 100% | 14.6963 | 14.6397 | 7.3398 | 15.80 | 5.4254 | 9.2709 |

- **Use 12.25 / 13.31 / 14.70 W for comparisons with the same monitor.** The reported 12.20 / 13.25 / 14.64 W are arithmetically correct under the assumed correction. At 99.07 Wh, raw projections are 8.09 / 7.44 / 6.74 hours. Actual usable capacity, workload and shutdown reserve matter.
- The “Coulomb-integrated” column actually uses the difference between two stored charge readings times mean voltage. Every charge value falls on steps of 64 milliamp-hours (mAh), exactly 1% of 6,400 mAh. The drops were 384, 448 and 512 mAh. One step over half an hour is about **2 W**. This easily accommodates the discrepancies. The trapezoid method averages adjacent powers over their time gap and covers seconds 2–1800, missing about 0.007–0.008 Wh at the beginning. Neither method independently calibrates the battery sensor.
- **Brightness** raised total power by 1.0565 then 1.3880 W. The 1.10 and 1.31 W increments belong to battery minus package. The actual 30→100% changes were 2.4445 and 2.4099 W. Dividing by 0.70 gives 3.492 and 3.443 W per full slider range. Straight-line fits give 11.149 and 5.793 W at zero. These are extrapolations from three sequential runs, with different fan activity, traffic and temperatures. No zero-brightness run, light meter or separate backlight meter. Slider percentage does not establish screen luminance.
- **Gram target** at nominal capacity is 7.62 W for 13 hours or 6.19 W for 16 hours. That requires 1.49–2.92 W below today's *idle*, or 4.63–6.06 W below 30% video. Compare identical light-use sessions and equal measured screen brightness. The Gram's actual matched runtime is unknown. A larger battery alone permits about 38% more power at equal runtime.

### Idle and observer cost

RAPL is Intel's estimate of energy used by chip regions. Divide the change in microjoules by elapsed seconds and one million for watts. The monitor handles a counter rolling over. Video package means agree with turbostat (another reader of related hardware counters) to within 0.001 W. The Linux region called “uncore” here tracks graphics (GFX) at 0.368 / 0.360 / 0.433 W. Don't count GFX twice. The separate platform reading (psys or SysWatt) stays near 0.38 W, below the package itself, so it cannot serve as whole-laptop power here.

| Full calibration reference | Battery W | Package W | Core W | GFX W | Package less core and GFX W | Battery less package W |
|---|---:|---:|---:|---:|---:|---:|
| Three 45 s sleep blocks, counters read only at boundaries | unavailable | 4.27267 | 0.75531 | 0.00053 | 3.51683 | unavailable |
| Two battery blocks, four readings each | 9.11228 | 4.23037 | 0.75589 | 0.00086 | 3.47362 | 4.88191 |

**9.11 W is a plausible short idle estimate.** The quick run gave 9.02215 W from four readings. The quoted split mixes rows and sums to 9.15 W. Using sleep-block package with battery-block power gives 4.83961 W outside the package. Sleep blocks themselves ranged from 4.164 to 4.482 W. The residual includes shared circuitry, display and memory-controller work and metering uncertainty. It gives no direct breakdown of the system-on-chip (SoC) or avoidable waste. Graphics rounded to zero still used measurable energy.

I reconstructed the missing core deltas in the saved calibration from each block's midpoint, interpolating between the surrounding sleep blocks. At two seconds the full run gives +16.69 and +21.12 milliwatts (mW), mean **18.91 mW**, plus about 1.22 mW graphics. Fitting all eight frequency blocks gives 36.20 millijoules per sample plus 1.31 mW constant, or 19.42 mW at half a sample per second. The quick pair averaged 15.13 mW core.

The **56.58 mW** estimate is the mean of +61.02 and +52.15 mW against interpolated battery references. Quick calibration gave **364.2 mW**. The full battery frequency fit predicts 41.86 mW at two seconds and an implausible negative constant. The full two-second package deltas were +27.89 and −250.18 mW, strongly influenced by the last sleep block. Two repetitions and shared references cannot support narrow uncertainty bounds, component-level precision or a universal correction for video. Calibration with a blocked package also cannot predict monitoring cost once deeper sleep works.

## 2 · What is actually keeping the package awake?

A core can sleep while the rest of the chip works. PC2, PC3, PC6 and higher numbers describe progressively deeper **package** idle states. Residency means time spent there. The power management controller (PMC) snapshots show PC2 advancing by 138,793,750 / 132,488,105 / 141,746,442 microseconds. Dividing by 1.8 billion gives 7.71 / 7.36 / 7.87%, close to turbostat's 7.68 / 7.33 / 7.84%. PC3, 6, 7, 8, 9 and 10 are exactly zero in all six snapshots. All 899 populated turbostat rows per run also show zero for the four deeper states it reported. This supports zero recorded since counter initialization through the last snapshot, subject to implemented counters and resets. The standalone 63.83% idle PC2 claim is in the notes, without an equivalent raw idle trace in the calibration.

### Wiring verified separately from controller labels

PCI Express (PCIe) links an endpoint such as the SSD to a host socket called a root port. The addresses below identify devices on this boot. I resolved their Linux device paths and cross-checked the root port numbers in the snapshots and live PCI identifiers.

| Endpoint | Verified parent | Likely PMC group | Confidence |
|---|---|---|---|
| Motorcomm 1f0a:6801 at 2c:00.0 | 00:1c.0, #5, 8086:773c | PMC0 SOUTHPORT_B | plausible shared group |
| Genesys 17a0:9767 at 2d:00.0 | 00:1c.5, #6, 8086:773d | PMC0 SOUTHPORT_B | plausible shared group |
| Kingston 2646:5028 at 01:00.0 | 00:06.0, #11, 8086:7ecb, labelled PXPE | PMC1 SOUTHPORT_E | strong circumstantial match |

POWER_NOTES assigns Ethernet the SD parent. The later checks got the three parent paths right. The separate Type-C root #16 at 00:07.0 was suspended at the 30% start. [Linux Arrow Lake PMC tables](https://codebrowser.dev/linux/linux/drivers/platform/x86/intel/pmc/arl.c.html) name registers. They do not prove which endpoint supplied a particular request on this board. I found no authoritative board-specific crosswalk establishing both assignments. Neither PCI function numbers nor an assumed universal four-ports-per-letter rule suffice. A repeated isolated change in the corresponding group would strengthen attribution. A second device can mask the first.

**LTR** is a latency tolerance report, the service delay hardware says it can tolerate. One microsecond (µs) is 1,000 nanoseconds (ns). The two halves of each supplied register agree for traffic with and without cache checks. The values decode correctly as 65 × 1,024 = 66,560 ns for B, 128 × 32 = 4,096 ns for E and 192 × 32 = 6,144 ns for the I/O extender (IOE) summary. None was ignored. The two IOE values differ. A single simultaneous reading cannot establish propagation or an exact PC3 cutoff.

**ASPM** lets a PCIe link save power between transactions. L1.1 and L1.2 are deeper versions of L1. Enabled means permitted. For the reported 116,736 ns ASPM L1.2 threshold, a valid 4,096 ns request at that link would be too restrictive while it persisted. The PMC group reading is neither a link residency counter nor proof of the request during SSD sleep. The threshold is not a package C-state limit. Device power states, link sleep and the SSD's internal states are separate.

### Missing evidence and other candidates

The supplied checks contain three selected LTR lines and a subset of live flags. There is **no complete power-gating dump, full LTR list or substate requirements matrix** in those two diagnostics files. Live debug files require root and this session cannot elevate. I cannot clear the omitted blocks. Power gating means disconnecting power to unused circuitry. S0ix is low-power idle of the wider platform. Its individual levels have different requirements. A failed S0ix condition need not prevent ordinary desktop PC3. Compare required bits with their documented polarity and live values for the same level. [Intel diagnostic tool](https://github.com/intel/S0ixSelftestTool) and [Linux live requirements rationale](https://lkml.iu.edu/2407.2/03958.html).

- B and E both lack the displayed D3 and gating indications. PMC0 PCIe deep request is 0 while PMC1's is **1**. Neither CPU C10 request is asserted. These describe the moment sampled and may be consequences. Check the firmware package ceiling before assigning blame to peripherals.
- **CNVI_D3_STS=0** deserves tracking. Integrated Wi-Fi was associated, Linux wireless power saving was on, and its PCI function was active. A zero or absent LTR does not exclude radio activity. Do not trade network latency for savings.
- **TCSS** handles Type-C, **XHCI** controls USB, **ME** is Intel's management engine, **ACE** handles audio, **NPK** is trace/debug hardware, **SBR** labels internal interconnect blocks and **DISP_VNN** concerns display power. Their complete live and required values are missing. Suspended USB controllers, hubs, camera, ME interface and mostly idle Thunderbolt reduce suspicion but cannot certify every internal block. Linux audio was active during playback. A later idle flag cannot describe that run. Preserve complete raw lines, including zero and ignored entries, for both PMCs.

## 3 · Driver checks before touching anything

**Runtime power management** means suspending one device while Linux stays awake. `control=on` forbids normal runtime suspension. `auto` allows the driver to try. D0 is usable, D3hot retains some power and configuration access, D3cold removes main power. PME means the hardware can signal a power event. The advertised states do not specify which event, board wiring, driver support or wake time. `PME-Enable-` in D0 is inconclusive. The `power/wakeup` setting concerns system wake and is distinct from runtime wake. [Kernel PCI power management](https://docs.kernel.org/power/pci.html).

### Ethernet · strongest abnormal link, deliberate workaround

Both ends advertise L1 and substates and both have them disabled. The live link is down with the interface administratively up. In Fedora's installed `dwmac-motorcomm.ko`, `motorcomm_probe` passes 0x4 to `pci_disable_link_state` at offset 0x420. The matching kernel header defines bit 2 as L1. The [driver submission](https://lwn.net/Articles/1052136/) describes problems with add-in cards. This confirms an intentional compatibility measure, without establishing that this specific onboard revision fails. The module points to `stmmac_simple_pm_ops`. Its three runtime callback slots in the installed stmmac module are empty, though system sleep callbacks exist.

**Do not override L1 or L1.2.** A writable switch does not establish safety. Cable detection, packet loss, delayed first traffic and failed resume would all violate the goal. Runtime auto may simply leave it active. The parent already uses auto. Neither a cable wake guarantee nor a specific data-loss defect on this board was established.

### SD reader · already has link sleep enabled

Both ends already enable L1, L1.1 and L1.2. The installed `sdhci-pci.ko` data table `sdhci_gl9767` at 0x3560 has **allow_runtime_pm = false** (byte 8 according to the running kernel's type metadata). Its dedicated runtime callbacks are empty. The table has a resume pointer but no chip-specific system suspend pointer. The [Genesys driver](https://codebrowser.dev/linux/linux/drivers/mmc/host/sdhci-pci-gli.c.html#2114) and [host driver](https://codebrowser.dev/linux/linux/drivers/mmc/host/sdhci-pci-core.c.html#2342) explain how the permission is used. Expect limited or no effect from auto. A [GL9767 suspend report and proposed fix](https://lkml.iu.edu/hypermail/linux/kernel/2605.2/13851.html) concerns whole-system sleep. It does not demonstrate desktop runtime insertion support or prove corruption on this reader. Avoid forced D3, driver removal and experiments with mounted media. Missed insertion or a reset during writes matters even without an established chip defect.

### Kingston NV3 · PS4 recommendation fails two checks

NVMe is the SSD command interface. APST is the drive's automatic idle-state schedule. The recorded table enables PS0–2 → PS3 after 2,000 ms. A zero timeout means no scheduled transition from that entry. It does not command a return to PS0. A feature query showing PS0 does not measure time in PS3. The 64 MiB host memory buffer (HMB) is the requested size of borrowed system memory, not proof of actual allocation or a RAM sleep veto. The reported `simple_suspend` quirk concerns system suspend.

1. The live controller limit and `default_ps_max_latency_us` are both 100,000 µs. [Linux NVMe selection logic](https://codebrowser.dev/linux/linux/drivers/nvme/host/core.c.html#2806) first checks **exit alone**. PS4 at 100 ms passes equality. The installed module likewise compares exit before adding entry. Changing a default alone also does not necessarily reprogram an existing controller.
2. The active primary and secondary policies allow **total** entry plus exit of 15 ms and 100 ms, with waits of 100 ms and 2,000 ms respectively. PS3 takes 10 + 50 = 60 ms and fits the second tier. PS4 takes 50 + 100 = 150 ms and fails it. **Raising only the default to 150,000 does not fix that.** With a wider secondary tier the deepest qualifying state can replace PS3 in that tier, rather than adding a later step.

Both descriptors report the same 0.30 W maximum, which tells us little about actual idle savings. A declared 100 ms exit can be visible on a first disk access. I found no reliable evidence for **SNV3S500G, SDU00103, 2646:5028** proving either a fixed 4,096 ns firmware bug, PS4 relaxing LTR above 116,736 ns, or a specific PS4 freeze/data-loss defect. [Kingston's product sheet](https://www.kingston.com/datasheets/SNV3S_en.pdf) does not establish these behaviors. Other SSDs' reports cannot settle this. A controller timeout or reset on a system disk can stall applications and jeopardize writes. **Exclude PS4 from the latency-preserving plan.** A transient policy is reversible, but lost writes are not. No SSD firmware, feature writes, HMB changes or controller resets.

## 4 · Other leads and measurement defects

- **Monitor can interfere with the test.** At line 1912 powermon reads the SSD temperature even with `--minimal`. The [NVMe temperature driver](https://codebrowser.dev/linux/linux/drivers/nvme/host/hwmon.c.html#91) requests a health log. I verified the installed `nvme_hwmon_read` calls `nvme_get_log`. Every two seconds coincides with the PS3 timer. These commands may disturb link or drive sleep even when normal disk statistics show no reads. How firmware handles them is unmeasured. There were 489 / 520 / 549 two-second intervals with zero ordinary operations. Logs are flushed to the filesystem each sample, which can create later writes. Flushing Python buffers does not guarantee a physical write each time. This can bias measured savings, though it cannot explain all the pre-run zeros.
- **Panel self refresh (PSR)** lets the panel hold a static image. Lines 738–741 miss the newer Source PSR/PanelReplay keys. Lines 1871–1881 assume the performance counter measures milliseconds. Two static DEEP_SLEEP readings with counter zero refute using that zero as 0% sleep here. Parse both labels, report instantaneous status and leave time percentage unavailable without a verified timer. No reason to force graphics settings.
- **Graphics** uses i915. A loaded xe module does not imply a second active GPU. RC6 is graphics idle time. Media tile idle near 97% and render idle near 79% are consistent with efficient video. They cannot identify the decoder. Codec fields are placeholders or absent. Check YouTube Stats for nerds for format, dropped frames and resolution, then briefly verify Video engine work in intel_gpu_top and Firefox decoder logs for VA-API, the hardware decoding interface. Stop profiling before measuring. Capability listings alone do not establish use.
- **CPU accounting differs materially.** Linux software time counters give 2.26 / 2.12 / 1.96% busy while turbostat hardware Busy% gives 4.73 / 4.57 / 4.39%. At 30%, Firefox, its isolated content process and KDE's compositor KWin alone sum to 41.6% of one core, already over 2.26% × 16. Don't infer precise total load from the smaller number. Check raw Linux tick accounting against hardware active time. The code also sums guest time twice if virtual machines run. Per-process percentages use one core as 100%. The asynchronous turbostat reader reuses the latest row, with three identical adjacent pairs in each run. Timestamp and deduplicate by reader sequence before event correlation.
- **Wakeups and interrupts.** A voluntary switch means a task yielded or waited. Reading process leaders misses other threads' switches and short-lived tasks. It cannot count actual chip wakes. KWin shows 239–251 switches/s, Firefox about 137–139, audio about 48. Local timers dominate at 2,712–2,895 interrupts/s, i915 at 233–269/s. The shared touchpad bus interrupt 35 averages 189 / 177 / 74 per second but appears in the saved top lists only 114 / 101 / 43 times out of 900, peaking above 4,200/s. Absence from a top list does not mean zero. Check all CPU columns over a longer untouched window. Three quiet seconds on two CPUs are weak evidence. Firmware interrupt counts (SMI) average about 16 per turbostat row. Compare without sensor polling before attributing them to the embedded controller.
- **Heat, memory and sound.** Fan duty by samples rose 77→84→92%, mean speed 1,399→1,562→1,705 revolutions/min and package temperature 43.4→44.4→45.1 °C. Changes in run order and accumulated heat can explain part of that. No fan wattage or fixed 42 °C trigger is established. The embedded controller (EC) manages fan response. Leave it automatic. The 90 W limits are ceilings. DDR5 memory temperatures cannot measure memory power or self-refresh. RAMWatt zero is uninformative. Audio had a stream in every sample, so test after playback stops and the 10 s audio timeout expires. Check any remaining stream owner before changing anything. No evidence for changing Wi-Fi, display resolution, graphics driver or memory settings.

## 5 · Reversible test sequence

Use a local session, save work, keep the same network and screen settings, leave the SD slot empty and Ethernet unplugged. Use equal warm-up and a static screen that stays lit. Reject windows containing dimming, suspend, charging or unexpected work. Keep turbo, processor preferences, power limits, fan policy and network power settings fixed. No permanent files in system configuration.

**A. Check firmware first.** Run the following separately from the power window. These commands only read state. A privileged local terminal is needed for the debug files. Keep output in memory-backed storage. The first command checks the package limit decoded by turbostat. Inspect the complete output if its labels differ.

```bash
audit_dir=$(mktemp -d /dev/shm/slimbook.XXXXXX)
sudo turbostat --debug --interval 1 --num_iterations 1 >"$audit_dir/cpu" 2>&1
grep -Ei 'pkg.*cst|pkg.*limit|package.*limit|cstate|locked' "$audit_dir/cpu"
cat /proc/cmdline
grep . /sys/devices/system/cpu/cpu0/cpuidle/state*/{name,desc,disable,latency}
test ! -e /dev/cpu_dma_latency || sudo fuser -v /dev/cpu_dma_latency
sudo journalctl -k -b | grep -Ei 'ASPM|_OSC|AER:|nvme.*(timeout|reset)|pcie.*error'
```

If firmware explicitly caps the package at PC2, stop chasing peripherals as a route past PC2. Ask Slimbook about BIOS N.1.17GOS11 and EC 1.20 with that evidence. A lock alone is harmless if the permitted state is deep. Unknown decoding is inconclusive. Do not write processor registers. The live boot line showed no explicit idle limit. CPU0 has intel_idle with all listed states enabled, deepest C3_ACPI requesting MWAIT 0x60. That's a core idle instruction, not a PC3 ceiling. Its advertised 1,048 µs latency is another reason to avoid promising instantaneous response. Check for software latency requests where available. Firmware errors and PCIe errors are relevant even when startup succeeds.

**B. Capture quiet idle.** This Bash function records complete PMC evidence before and after a 10-minute window. No NVMe health queries, per-process scanning, device configuration reads or terminal repainting during the window. Run in the same shell as A. Keep the terminal hidden. Use a fresh label per run.

```bash
capture_idle() {
  local out="$audit_dir/$1.txt"
  test ! -e "$out" || return 1
  sudo python3 -I -S - >"$out" <<'PY'
from pathlib import Path
import time, statistics
b = Path('/sys/class/power_supply/BAT0')
pmc = Path('/sys/kernel/debug/pmc_core')
def read(name):
    return (b/name).read_text().strip()
def dump(p):
    try:
        print(p, p.read_text().strip(), sep='\n')
    except OSError as e:
        print('UNAVAILABLE', e)
def snapshot():
    print('boundary', time.monotonic())
    for name in ('package_cstate_show die_c6_us_show ltr_show substate_requirements '
                 'substate_live_status_registers pch_ip_power_gating_status '
                 'substate_residencies slp_s0_residency_usec').split():
        dump(pmc/name)
    for dev in '00:1c.0 2c:00.0 00:1c.5 2d:00.0 00:1f.3 00:14.3'.split():
        for key in ('control','runtime_status','runtime_suspended_time'):
            dump(Path('/sys/bus/pci/devices')/('0000:'+dev)/'power'/key)
    for path in ('/proc/interrupts','/proc/diskstats',
                 '/sys/class/backlight/intel_backlight/brightness'):
        dump(Path(path))
time.sleep(60)
snapshot()
start = time.monotonic()
watts = []
for k in range(61):
    time.sleep(max(0, start + 10*k - time.monotonic()))
    if read('status') != 'Discharging':
        raise SystemExit('Discard this run, battery status changed')
    w = abs(int(read('current_now'))) * int(read('voltage_now')) / 1e12
    watts.append(w)
    print('sample', time.monotonic()-start, w)
snapshot()
print('mean W', statistics.mean(watts))
PY
  local result=$?
  [ "$result" = 0 ] || return "$result"
  tail -1 "$out"
}
capture_idle stock1
```

Check for UNAVAILABLE lines. Divide each package counter increase by elapsed boundary seconds × 1,000,000 to obtain the fraction asleep. Compare the increase in runtime suspended milliseconds to the window length in milliseconds. Use a separate `sudo turbostat --quiet --Summary --interval 30 --num_iterations 10` run redirected to memory for package watts and core activity. Keep that collector identical between comparisons. Inspect live requirements repeatedly in separate short diagnostic runs. Reading registers and drawing terminal output can wake the machine. Files in /dev/shm disappear on reboot, so copy results to the project after measuring.

**C. Establish noise and isolate monitoring.** Repeat B unchanged. Then use B with only SSD temperature reads added every two seconds in a separate terminal, redirecting output away from the screen. Stop that loop and repeat B. For example, identify the NVMe sensor by reading `grep . /sys/class/hwmon/hwmon*/name`. Set `sensor` to that directory's temp1_input and run `timeout 670 bash -c 'while cat "$1" >/dev/null; do sleep 2; done' _ "$sensor"` alongside the 11-minute capture. For a matched timing control substitute /dev/null as the input file. Compare E, IOE, PC2 and deeper time, battery and first-access behavior. If polling changes them, omit that sensor in future power runs. This isolates an observer effect. It cannot prove a particular SSD state. Test the full quiet monitor separately, then one log destination at a time. Never use NVMe commands, repeated PCI scans or a live sensor dashboard to observe the quiet interval.

**D. Test software and display separately.** Start each comparison from stock. Close one optional active application at a time, restore it after the interval and repeat. Start with visible terminal redraws or dashboards, then an idle browser. Preserve network services. Check whether audio runtime suspended time advances after stopping playback. Compare a static lit desktop with a separate brief display-off idle window only if the power button or KDE controls can restore the same screen settings without suspending the system. Restore immediately afterward. A deep-state change implicates the display path or compositing, without isolating the backlight. A power reduction from simply removing useful output is not a leak fix. Reverse the order of the three brightness tests using the same cached or local clip to separate heat drift from the brightness curve.

**E. Empty SD slot first, optional permission test only.** Check the addresses again with `readlink -f /sys/bus/pci/devices/0000:{2c,2d,01}:00.0`. Keep the parent unchanged. Only use the following helper for the two listed unused endpoints, from the same Bash session as B. It changes one permission, verifies the starting state, restores it on normal shell exit or interruption and prints the final value. A crash or forced kill can bypass a shell trap. No permanent rule is installed.

```bash
trial_auto() (
  case "$1" in 2d:00.0|2c:00.0) ;; *) exit 2 ;; esac
  p="/sys/bus/pci/devices/0000:$1/power"
  old=$(cat "$p/control") || exit 1
  [ "$old" = on ] || exit 1
  sudo -v || exit 1
  restore_control() {
    printf '%s\n' "$old" | sudo tee "$p/control" >/dev/null
    cat "$p/control"
  }
  trap restore_control EXIT
  trap 'exit 130' INT TERM HUP
  printf 'auto\n' | sudo tee "$p/control" >/dev/null || exit 1
  sleep 60
  grep . "$p"/{control,runtime_status,runtime_suspended_time}
  [ "$(cat "$p/runtime_status")" = suspended ] || exit 0
  capture_idle "$2" || exit 1
  read -r -p 'After the supervised wake check, press Enter to restore. ' reply
)
trial_auto 2d:00.0 sd1
```

If it stays active, stop this branch. If suspended, test a spare nonvaluable card with automatic mounting off. Compare insertion-to-detection with stock, verify read-only access and clean removal, then check it sleeps again. Do not remove mounted media. Restore before further tests. Only if the child reliably suspends and wakes but its parent remains active should a **separate** comparison hold the tested child at auto and vary just 00:1c.5 from on to auto. Use the same save/restore procedure, restoring the parent first. Skip that branch if the reader fails to suspend. No manual forcing of a sleep state.

**F. Ethernet second, only from the local console with an unused jack.** No remote session, network mount, bridge or connection relying on it. If even temporary failure of cable detection is unacceptable, skip this test. Run `trial_auto 2c:00.0 eth1` with the driver workaround intact. The helper restores on an active result. If it actually suspends, compare cable-to-link and first successful packet with stock using an isolated test peer that cannot change the default route. Check repeated unplug/replug, first packet after idle, loss, throughput and the slowest few percent of response times. No extra negotiation delay or failed first packet is acceptable. Keep Wi-Fi unchanged. Restore before the next test. **No link overrides, wake policy edits or forced power-off.**

For either endpoint, if restoration fails, restore its recorded original value from the local terminal, for example `echo on | sudo tee /sys/bus/pci/devices/0000:2d:00.0/power/control` for SD, replacing 2d with 2c for Ethernet. Verify readback and normal operation. Check `sudo journalctl -k -b --since '20 minutes ago'` for PCIe errors, driver resets, timeouts and storage errors. Stop on any error or missed wake. Use a clean reboot after safely unmounting removable storage if recovery is needed. A no-op auto test cannot exclude an active device as a blocker.

**G. SSD last, observation only.** Compare true quiet windows with normal file access using current APST. Collect one complete LTR reading after a quiet interval and a separate one just after an ordinary read of an existing uncached file. Check disk counters for intervening writes. Repeat. If E changes with SSD activity, that supports the mapping. If it stays at 4,096 ns, state, aggregation and firmware remain unresolved. Neither outcome proves PS4 behavior. Obtain a vendor trace or qualified driver/firmware evidence before revisiting. Do not mask LTR, force ASPM globally, change interrupt timing, disable turbo or reduce power limits.

**Acceptance rule.** Compare stock → one change → stock, with at least three paired repetitions of promising results and reversed order on a later pass. Hold brightness, power profile, charge range, room temperature, fan starting condition and workload steady. Retain only savings that exceed repeat-to-repeat variation, reverse on rollback and survive a 30-minute matched playback and light-use check. Verify no loss of throughput, smooth frames, input response, wake reliability or network latency. Repeat sleep/resume and device wake checks before any permanent proposal. If single changes show device sleep but no package effect, hold one independently safe change fixed and vary the next to test masking. If none are safe or effective, take the firmware limit, full PMC captures and driver findings to Slimbook. There is no defensible wattage promise yet.
