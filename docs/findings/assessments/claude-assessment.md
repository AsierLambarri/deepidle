# powershock: independent audit (Claude)

- **Written:** 2026-12-23, about 16:30 CET. **Revised the same evening after a full verification pass** (§0.5 lists every correction).
- **Auditor:** Claude (Claude Code, model Opus 5.5)
- **Mode:** strictly read-only. **Nothing on the laptop was changed.** No `sudo` was used, because it needs a password. Every root-only fact here (pmc_core debugfs, full `lspci -vvv`, `nvme` admin commands) comes from your existing logs. Everything that can be read without root I re-read live.
- **Scope:** your five questions: (1) are the measurements sound, (2) is the `pmc_core` diagnosis right, (3) pitfalls to know before testing, (4) leaks you may have missed, (5) a test plan that changes one thing at a time and can always be undone.

---

## 0. Method, sources and confidence labels

### 0.1 What I read

- `POWER_NOTES.md`, `DICTIONARY.md`, `logs/20261223_diagnostics/{baseline_summary.md, checks.md}`
- Both calibrations: `calibration.md` and `calibration.json`, including all 21 raw per-block records each
- All three YouTube runs: `summary.md`, `snapshot_start.json`, `snapshot_end.json`, and **all 900 raw samples** of each `samples.jsonl`
- `tools/powermon.py` (sampling loop, battery, RAPL, PSR, turbostat reader, log writing) and `tools/calibrate.py` (anchor and drift-correction logic)

### 0.2 What I checked live (no root needed)

`ip link`, `nmcli`, `ethtool`, PCI sysfs (`power/control`, `runtime_status`, `link/*` ASPM files, `/sys/bus/pci/slots`), the topology via `readlink`, `nvme_core` module parameters, `/sys/class/nvme/nvme0/power/*`, `intel_pmc_core` module parameters, cpuidle states, `/sys/power/suspend_stats/*`, the LPIT residency counters, the kernel journal for this boot, `sudo` entries in the journal (to see exactly what the earlier checks ran), USB runtime PM, and the UPower battery history over D-Bus.

### 0.3 Kernel source I read

**Your exact kernel, verified.** The first draft used mainline `master`. In the verification pass I re-checked every claim against the exact source of the kernel you run:

- **Upstream stable `v7.3.10`** (Makefile: `VERSION = 7`, `PATCHLEVEL = 3`, `SUBLEVEL = 10`), fetched from kernel.googlesource.com.
- **Fedora's own tree:** tag `kernel-7.3.10-0` of `cki-project/kernel-ark` on GitLab. This is the source Fedora builds `7.3.10-300.fc45` from; the tag date is 2026-12-19, which matches your kernel's build.
- **Result: all 17 files below are byte-for-byte identical** between Fedora's tag and upstream v7.3.10. Fedora carries no patch in any code path this audit relies on.
  - `drivers/nvme/host/{core.c, pci.c}`
  - `drivers/pci/{pci.c, pci-driver.c, pcie/aspm.c, pcie/portdrv.c}`
  - `drivers/net/ethernet/stmicro/stmmac/{dwmac-motorcomm.c, stmmac_main.c}`
  - `drivers/mmc/host/{sdhci-pci-core.c, sdhci-pci-gli.c}`
  - `drivers/platform/x86/intel/pmc/{core.c, arl.c, mtl.c}`
  - `drivers/base/power/sysfs.c`
  - `tools/power/x86/turbostat/turbostat.c`
  - `arch/x86/events/intel/cstate.c`
  - `drivers/idle/intel_idle.c`
- I also read v7.3.10's `drivers/nvme/host/hwmon.c`, `drivers/platform/x86/intel/pmc/{core.h, cnp.c}`, `drivers/pci/pci.h` and `include/linux/pci.h`. These were not diffed against Fedora's tree.
- **Fedora's config** (`/boot/config-7.3.10-300.fc45.x86_64`):
  - `CONFIG_PCIEASPM_DEFAULT=y`, so the ASPM policy is "default", meaning whatever the BIOS set.
  - `CONFIG_INTEL_PMC_CORE=m`, `CONFIG_DWMAC_MOTORCOMM=m`, `CONFIG_MMC_SDHCI_PCI=m`, `CONFIG_NVME_CORE=m`, `CONFIG_HOTPLUG_PCI_PCIE=y`, `CONFIG_ACPI_LPIT=y`.
- **Live parameters matched the source:** names, defaults and permissions of `apst_*`, `ltr_ignore_all_suspend` and `warn_on_s0ix_failures`.
- **No CachyOS material was used anywhere** in this audit. One web report from a CachyOS user is quoted in §4.2, clearly marked as coming from a different distribution.

### 0.4 Confidence labels

- **[CONFIRMED-DATA]:** I reproduced it from your raw logs or from live sysfs.
- **[CONFIRMED-SOURCE]:** shown by kernel source; quoted below.
- **[LIKELY]:** strong circumstantial evidence, not proven.
- **[UNVERIFIED]:** claimed, but the saved evidence cannot support it.
- **[WRONG]:** contradicted by data or source.
- **[PLAUSIBLE]** / **[SPECULATION]:** my reasoning only; treat it as a lead, not a finding.

### 0.5 Verification pass: what was re-checked, and what I got wrong in the first draft

After you asked me to make sure nothing false was claimed, I re-checked every technical and numeric claim in this file. Sources: the exact v7.3.10 / Fedora source (§0.3), the raw `samples.jsonl` and `calibration.json` files, and live sysfs, the journal and the UPower history. The web-research subagent's report was also checked, and two of its claims were fetched again directly (§4.2).

**Errors in my first draft, now corrected in place:**

| # | Where | First draft said | Corrected to | Why |
|---|---|---|---|---|
| 1 | §1 item 5, §5.1 | Suspend drain ≈ 2.5 W (range 1.8–3.4 W), from "4% in 1.61 h" | **≈ 2.6–3.1 W** | UPower logs the *moment* the integer percentage changes. 50% was logged at 13:32:29 and 45% at 15:11:58, so the drop is ≈ 5.0–5.3%, not 4%, and 2 min 39 s of that window was awake use before the lid closed. The full recomputation is in §5.1 |
| 2 | §1 item 5, §3.2(f), §5.1, §9 | During suspend **every** LTR was ignored, so a non-LTR blocker is **proven** | Every LTR **except the ME's** (index 6) was ignored. A non-LTR blocker is **strongly suggested, not proven** | `pmc_core_ltr_ignore_all()` ends with `pmc_core_send_ltr_ignore(pmcdev, 6, 0)`, which deliberately keeps the ME's LTR. Your `ltr_show` excerpt lists the ME as zero ("non-zero entries" shows only indices 1, 25 and 41), so it is unlikely to be the culprit, but that was an awake snapshot |
| 3 | §6 Step 1b, §4.1 | "Suspend with the Ethernet driver unbound" isolates the Ethernet | **Replaced** with "suspend with the Ethernet's ASPM re-enabled" | In `pci_pm_suspend_noirq()` an unbound device (`!pm`) is never put into D3. And the L1 disable lives in the *link* state, which survives unbinding. So the unbound test could give a false "not the Ethernet" |
| 4 | §6 Steps 3a / 4b | "If SOUTHPORT_B stays at 66,560 ns after unbinding the Ethernet, the SD reader sends it" | **Inconclusive** if unchanged | An unbound function stays in D0 and its last LTR is not necessarily withdrawn |
| 5 | §2.7 row 10 | Touchpad IRQ 35 "up to about 890/s" | **Up to ≈ 4,200–4,300/s**, in 12.7% / 11.2% / 4.8% of samples | Recount over all 2,700 samples |
| 6 | §1 item 3 | Same-condition wall difference "up to 0.75 W" | **0.73 W** (`no_procs_2s`: 8.546 vs 9.278 W) | It was inconsistent with §2.6 |
| 7 | §2.6 | "Six of **nine** conditions show a negative ΔPkg" | Six of the **eight** non-anchor conditions | Recount |
| 8 | §2.4, §5.2, §5.6 | Cores "about 99% in C10" / "reach C10 fine" | C3_ACPI (MWAIT hint 0x60) takes **87–97% of idle time** since boot (cpu0 / 4 / 8 / 15). The hint *requests* C10; the core itself goes to its deepest core state | The 99% figure was not supported |
| 9 | §2.2 | First charge step at "56 s" | **58 s**; Coulomb error "6–7%" → **+6.0% and +7.6%** | Recomputed |
| 10 | §1 item 3, §2.6 | Core overhead 37.3 mJ/sample, R² 0.990, 18.4 mW | **36–37 mJ/sample, R² 0.990–0.995, 18–19 mW at 2 s**, depending on how the anchors are subtracted. `quick_cal` R² ≈ 0.1–0.2 | Re-fitted twice with different anchor handling. The conclusion is unchanged |
| 11 | §5.1 | Awake after resume "≈ 11–12 W" | **≈ 11–15 W** (1% per 4:00–5:31 min) | Recomputed from UPower |
| 12 | §5.3 | SoC +0.34 W during video | **+0.33 W** | Arithmetic |
| 13 | §3.2(c), §1 item 7 | Ethernet `control=auto` is a no-op partly because "the driver has no runtime-PM callbacks" | The decisive reason is the **probe-time reference that is never dropped** (plus `stmmac_open()`'s). Missing callbacks alone would *not* prevent runtime D3 | `pci_pm_runtime_suspend()` still puts a device in D3 when the driver has no runtime callback |
| 14 | §3.1 | SOUTHPORT mapping `[CONFIRMED-SOURCE + DATA]` | **Index numbers** confirmed by source. **Which root ports** sit behind SPB / SPE is **[LIKELY]**, now with ACPI support (`RP05` / `RP06` names) | No public document maps SOUTHPORT_B to RP5–8; it is an inference |
| 15 | several | "SMI-based Kingston drives" | **Silicon Motion–based** (KC2000 = SM2262, A2000 = SM2263) | "SMI" also means System Management Interrupt in this file |
| 16 | §3.2(e) | The `PS: 0` read-back "proves nothing / many drives report the host-set state" | Softened: it **cannot show** whether APST ever enters PS3. I have no source for what this particular drive reports | That was an overstatement |
| 17 | §3.2(c) | 1c.5's hot-plug is "probably for SD Express" | Marked **[SPECULATION]** | No evidence either way |
| 18 | §1 item 12, §5.1 | Expected gains and "healthy S0ix = 0.3–0.6 W" stated as facts | Marked as **rough expectations, not measurements of this model** | No measured reference for this laptop |
| 19 | §5.2 | Uncore clock 1500 MHz "at idle and during video" | **During video** (no idle turbostat data was saved) | Unsupported half removed |
| 20 | §5.3 | DRAM "can't self-refresh" in PC0 / PC2 | Softened: DRAM self-refresh normally needs package C3 or deeper on Intel client chips; with the package capped at PC2 it **probably** stays out of self-refresh | General knowledge, not verified on this chip |
| 21 | §4.2 (web research) | Subagent: the GL9767 UHS-II wake-up fix (Nov 2026) is "probably not in 7.3" | It **is** in your 7.3.10 (`sdhci_gl9767_uhs2_wait_wakeup()` is in `sdhci_gl9767_set_clock()`) | Read in the source |

**New findings from the verification pass** (details in the sections named):

- **N1. `powermon.py` sends the SSD a command every sample** (§2.6, item 5; §5.10). It reads `temp1_input` from the NVMe hwmon device each sample, and in v7.3.10 every such read runs `nvme_get_log(... NVME_LOG_SMART ...)`, an admin command, with no caching. PS3 needs 2,000 ms of idleness, and the monitor samples every 2 s. Whether an admin command resets this drive's idle timer is drive-specific and unverified, but every monitored run may have kept the SSD out of PS3. **Never run `powermon` during the NVMe tests.**
- **N2. A Kingston simple-suspend precedent on TUXEDO (Tongfang-family) boards** (§4.1). `nvme/host/pci.c` excludes Kingston NV1 (`2646:500f`) and A2000 (`2646:2263`) from simple suspend on some TUXEDO boards "to save a lot of energy with s2idle sleep". Your NV3 (`2646:5028`) uses simple suspend because of the BIOS. This is a second s2idle suspect, testable with a one-boot `nvme.noacpi=1` (§6, Step 7b).
- **N3. All three relevant root ports (RP05, RP06, RP11) have ACPI power resources** (`power_resources_D0` / `D3hot` = `LNXPOWER:01/02/03`), i.e. firmware support for D3cold (RTD3). The Ethernet L1 disable therefore matters during suspend **only if RP05 is not powered off**. That is unknown, and it is why Step 1b tests it directly.
- **N4. The Ethernet link has no L0s either.** There is no `l0s_aspm` file for `2c:00.0`, and sysfs only shows the states a link supports. So with L1 disabled, the link really is held in full-power L0 whenever the NIC is in D0.
- **N5. No `pkgc_ltr_blocker_show` or `s0ix_blocker` on Arrow Lake-H in 7.3.10.** Both debugfs files exist in the code, but only on platforms that define `pc_guid` / `s0ix_blocker_maps`, and `arl.c` / `mtl.c` define neither. Don't look for them.
- **N6. Independent confirmation of the Ethernet suspend problem** (§4.2). TUXEDO's FAQ (update dated 05.11.2025, re-fetched and quoted) says the mainline YT6801 driver "causes significantly increased power consumption during suspend on Intel-based devices", and that TUXEDO went back to its DKMS driver on those models.

---

## 1. Executive summary: the things that matter most

1. **[CONFIRMED-DATA] The battery-draw numbers are sound.** I cross-checked them with a method independent of `current_now`: the timing of the battery-percentage steps. It gives 12.33 / 13.26 / 14.66 W, against V×I means of 12.33 / 13.29 / 14.70 W over the same windows. That is agreement within 0.3%. Details in §2.1.

2. **[WRONG] The "Coulomb Avg" row (12.30 / 14.09 / 15.80 W) is an artefact.** `charge_now` moves in exact 64 mAh steps (1% of 6400 mAh), so start-minus-end counts are quantised to about ±1 Wh per 30-minute run, which is about ±2 W. Delete that row or replace it with the step-timing method. Details in §2.2.

3. **Monitor overhead:**
   - **[CONFIRMED-DATA]** The **CPU-core** cost is about 18–19 mW at 2 s. My re-fits of `full_cal` give 36–37 mJ/sample with R² = 0.990–0.995, depending on how the anchors are subtracted.
   - **[NOT RESOLVED]** The **"~57 mW wall"** figure is the mean of two blocks, and its uncertainty is far larger than the value. Wall power for the same condition varies by up to 0.73 W between rounds, and other rows of the same table show +262 mW for the *lightest* mode and −200 mW for another. The honest statement is: at 2 s, the wall overhead is below what 45-second blocks can resolve (about 0.3 W); the core-domain cost is about 19 mW.
   - **[NEW]** A bigger observer effect than either: the monitor sends the SSD a SMART admin command every sample (§2.6, item 5).
   - Details in §2.6.

4. **The SOUTHPORT reading is right, with one inferred link.**
   - **[CONFIRMED-SOURCE]** Your index 41 is exactly 28 + 13 in the kernel's Arrow Lake-H maps (PMC1 `SOUTHPORT_E`), and the raw LTR decodes are correct.
   - **[LIKELY]** `PMC0:SOUTHPORT_B` covers root ports 5–8, which hold `00:1c.0` (Ethernet; ACPI name `RP05`) and `00:1c.5` (SD reader; `RP06`). `PMC1:SOUTHPORT_E` is the NVMe's port `00:06.0`.
   - No public document maps SOUTHPORT letters to root ports, so this part is an inference. It is consistent with everything observed.
   - Details in §3.1.

5. **[NEW, and the biggest finding] Suspend (s2idle) is broken.**
   - The lid was closed from 13:35:08 to 15:11:53 (97 min).
   - During that time `intel_pmc_core` was ignoring every LTR **except the ME's** (`ltr_ignore_all_suspend=Y`, the kernel default; the driver deliberately keeps index 6, ME). Both suspects, SOUTHPORT_B and SOUTHPORT_E, **were** ignored.
   - Yet the hardware reached **neither PC10 nor S0ix**: `total_hw_sleep=0`, `low_power_idle_cpu_residency_us=0`, `low_power_idle_system_residency_us=0`.
   - **Cost: about 2.6–3.1 W while "asleep"** (corrected; see §5.1 for the calculation from the UPower step times). Working S0ix suspends typically draw well under 1 W. I have no measured figure for this exact model.
   - **Consequence:** the two LTR "culprits" cannot be the whole story. The remaining blocker is very probably not an LTR at all (the ME's LTR read 0 when awake), but that is strongly suggested, not proven.
   - Details in §5.1.

6. **[WRONG] "Ethernet ASPM is disabled despite hardware support" really means the *driver* disables it.**
   - `dwmac-motorcomm.c` calls `pci_disable_link_state(pdev, PCIE_LINK_STATE_L1)` unconditionally "for safety", because some YT6801 add-in cards lose MSI interrupts with ASPM.
   - Disabling L1 also disables all L1 substates (ASPM and PCI-PM L1.1/L1.2). The link supports no L0s either, so in D0 it never leaves full-power L0. In D3hot it can reach L1.0 but never L1.2, unless the firmware cuts power to its root port (D3cold). RP05 has ACPI power resources for that, but whether it is used during s2idle is unknown.
   - **[LIKELY]** It is the leading candidate for the blocker in item 5. TUXEDO independently reports that the mainline YT6801 driver "causes significantly increased power consumption during suspend on Intel-based devices" (§4.2).
   - It can be undone live, for this one device only, through sysfs. Details in §3.2(b); tested by Step 1b.

7. **[WRONG] "Set `power/control=auto` and Ethernet, SD reader and NVMe will sleep and wake on demand."** By the kernel source, all four writes are **no-ops**:
   - **Ethernet:** the PCI core takes a runtime-PM reference before probe (`local_pci_probe()`), and `dwmac-motorcomm` never drops it. On top of that, the interface is administratively UP, waiting for a cable (`<NO-CARRIER,…,UP>`), and `stmmac_open()` holds a second reference.
   - **SD reader:** the GL9767 entry in `sdhci-pci-gli.c` does **not** opt in to runtime PM (`allow_runtime_pm` is set only for GL9763E).
   - **SD root port `00:1c.5`:** it is a **PCIe hot-plug slot** (`pciehp: Slot #5`), which the kernel refuses to put into D3.
   - **NVMe:** `nvme-pci` never uses runtime PM.
   - Details in §3.2(c).

8. **[WRONG mechanism] "Raise `default_ps_max_latency_us` to ≥150000 to unlock PS4."**
   - That parameter is compared with the **exit latency only**. PS4's exit latency of 100,000 µs already passes, because 100,000 is not greater than 100,000.
   - The real gate is `apst_secondary_latency_tol_us=100000`, compared with **enlat + exlat = 150,000 µs**.
   - Raising `default_ps_max_latency_us` would change **nothing**.
   - It can be tested live with no reboot: `apst_secondary_latency_tol_us` is writable (0644), and writing `pm_qos_latency_tolerance_us` rebuilds the table.
   - Side effects: PS3 drops out of the table; the worst-case wake becomes 100 ms; and the drive declares the **same 0.30 W** for PS3 and PS4, so there is no declared power gain. Details in §3.2(d).

9. **[UNVERIFIED] "In PS3 the NVMe still advertises 4,096 ns."**
   - That LTR was a single snapshot taken at an unknown drive state.
   - The drive was being written to in about 39–46% of 2-second intervals during the runs. On top of that, the monitor itself sent it a SMART admin command every 2 s (§2.6, item 5).
   - The `PS: 0` read-back cannot show whether APST ever enters PS3.
   - Also, `PMC1:PCIE_DEEP_PM_REQ_STS = 1` (NVMe side requesting deep PM) against `PMC0:… = 0` (SoC side not) hints that the **SoC side (Ethernet/SD)** is the worse problem. Details in §3.2(e) and (h).

10. **[WRONG] `POWER_NOTES.md` §3.C.1 names `00:1c.5` as the Ethernet's parent root port.** It is `00:1c.0` (`control=auto`). `00:1c.5` is the SD reader's parent.

11. **Other leak signals found** (§5):
    - The core domain at **0.75 W while idle** is a symptom of the stuck package, not a sign of health.
    - Rest-of-system rises by **+2.0 W during video** compared with idle at the same brightness.
    - About **one SMI every 2 s**, i.e. once per monitor sample. turbostat's `SMI=16.1` is a sum over 16 CPUs.
    - The runs were **not hands-off**: touchpad IRQ bursts, konsole, ssh, `agy`, `gpclient`.
    - The **codec was never recorded** (`<CODEC>`).
    - Wi-Fi RX was only **about 0.5–0.9 Mbit/s** for "1080p60".

12. **Upside if the blockers are fixed. These are rough expectations from how these chips usually behave, not measurements of this laptop; treat them as a hypothesis to test:**
    - Idle package power from about 4.3 W to perhaps 1–1.5 W, plus DRAM self-refresh and a quieter fan, so idle at 30% brightness might go from **9.1 W to roughly 5.5–6.5 W**.
    - Suspend from about 2.6–3.1 W to well under 1 W.
    - Video playback gains less, maybe 1–2 W, because a 60 fps decode wakes the chip every frame.

13. **Recommended order** (§6):
    1. Pure diagnostics first: the PMC's own S0ix failure report, then an LTR-ignore bisection.
    2. Ethernet: re-enable ASPM on that one link (live, reversible), then repeat the suspend test. Unbinding the driver is **not** a reliable isolation test (§0.5, row 3).
    3. SD reader.
    4. NVMe PS4 **last**, because it is the riskiest for data and latency and has the least evidence behind it.

14. **[NEW, CONFIRMED-SOURCE] `powermon.py` pokes the SSD every sample.**
    - Reading the NVMe hwmon temperature issues a SMART "Get Log Page" admin command each time; v7.3.10 `hwmon.c` has no caching.
    - The drive only enters PS3 after 2,000 ms of idle, and the monitor samples every 2 s.
    - Whether this resets the drive's idle timer is unverified, but it makes monitored runs unusable for judging NVMe idle states. Details in §2.6, item 5.

15. **[NEW, LEAD] The NVMe's suspend mode is a second s2idle suspect.**
    - The kernel already exempts two older Kingston models (NV1, A2000) from "simple suspend" on some TUXEDO boards, to save s2idle energy.
    - Your NV3 is in simple suspend because the BIOS asks for it.
    - It can be tested for one boot only, with no permanent change (§6, Step 7b).

---

## 2. Q1: Are the measurements mathematically sound?

### 2.1 Battery discharge (YouTube runs): [CONFIRMED-DATA]

**How `powermon.py` measures it:** `BAT0/power_now` does not exist on this battery (verified live), so the tool uses `|voltage_now × current_now|` on each 2-second sample (`powermon.py`, the "1. Battery & AC" block). That is correct. `current_now` changes in 72–75% of samples, so the gauge updates roughly every 2–3 s. That is fine for 30-minute means.

**Independent cross-check I added.** `charge_now` moves in exact 64 mAh steps, which is the gauge's percentage × 6400 mAh. Timing the first and last step inside each run gives an average power integrated by the gauge itself, without using `current_now`:

| Run | Steps between first and last | Window | Mean V in window | Step-timed W | V×I mean, same window | Reported mean (whole run) |
|---|---:|---:|---:|---:|---:|---:|
| 30% | 5 × 64 = 320 mAh | 0.416 h | 16.03 V | **12.33 W** | 12.33 W | 12.25 W |
| 65% | 6 × 64 = 384 mAh | 0.455 h | 15.72 V | **13.26 W** | 13.29 W | 13.31 W |
| 100% | 7 × 64 = 448 mAh | 0.472 h | 15.43 V | **14.66 W** | 14.70 W | 14.70 W |

Agreement is within 0.3%. Caveat: both methods use the same fuel gauge, so absolute accuracy is the gauge's (typically ±1–3%). For A/B comparisons on this laptop that is perfectly adequate.

**Other checks:**

- **Mean vs median:** 12.25 vs 12.06 W in the 30% run. The skew comes from bursts (max 16.8 W). The mean is the right statistic for energy and runtime.
- **"Bias-corrected" values:** 12.252 − 0.0566 = 12.195 W, and 99.07 / 12.195 = 8.12 h; the arithmetic is correct. But the −56.6 mW correction rests on a non-measurement (§2.6). Its size (0.5%) makes it harmless, but present it as "±0.3 W unknown", not as a precise correction.
- **Kernel version:** all six snapshots say `7.3.10-300.fc45`, not 7.3.9 as in the notes.

### 2.2 The "Coulomb Avg" row is broken: [WRONG]

- **30% run:** start 4608 mAh, end 4224 mAh, which is 384 mAh = 6 steps. But the first step came at sample 28 (58 s in) and the last at sample 777 (1,556 s, about 4 minutes before the end). So true consumption was between 6 and 7 steps.
- **Size of the error:** quantisation is ±64 mAh ≈ ±1 Wh per 30-minute run ≈ **±2 W**. That is why the 65% and 100% runs show 14.09 and 15.80 W, **+6.0% and +7.6%** above their V×I means.
- **Fix:** remove the row, or use the step-timing method above (or a linear fit over all step times).

### 2.3 Backlight swing: [CONFIRMED, with caveats]

- **Reproduced:** an ordinary least-squares (OLS) slope over the three runs is 0.0349 W per brightness percent, so **3.49 W from 0 to 100%**. The intercept is 11.15 W if computed from the *uncorrected* means (11.10 W from the corrected ones; `analyze.py` mixes the two, a trivial inconsistency).
- **Sanity check passes:** RAPL package power stays flat (5.35–5.43 W) across brightness, so the whole increase sits in rest-of-system: 6.86 → 7.96 → 9.27 W. That is as expected, because the backlight is not on the Intel package.

**Caveats:**

- **Three points, one run each:** no repeats, so no error bars. A realistic uncertainty is about ±0.3 W on the swing.
- **Order confound:** the runs went 30 → 65 → 100% in time, while state of charge fell from 72% to 50%, package temperature rose from 43.4 to 44.4 to 45.1 °C, and the fan went from 1399 to 1562 to 1705 RPM. Part of the slope is extra fan power and silicon leakage. That part is small (≲0.1–0.2 W) but it is not zero.
- **The curve is convex:** +0.30 W per 10% from 30 to 65%, but +0.40 W per 10% from 65 to 100%. So the "0% backlight floor" (11.15 W) is an extrapolation.
- **The content was not identical:** Wi-Fi RX was 105 / 107 / 65 KB/s. The decode load looks the same (gt1 RC6 96.8 / 96.9 / 96.9%), but the bitrate was not.

**Verdict:** "about 3.4–3.5 W full swing, about 1.05 W at 30%" is reasonable. The display backlight is **not** the leak.

### 2.4 The idle breakdown (9.11 W): arithmetic [CONFIRMED]; interpretation partly [WRONG]

**Source blocks in `full_cal`:**

- `anchor_bat_10s` wall power: 9.140 and 9.084 W, mean **9.112 W**.
- `anchor_sleep` package power: 4.164 / 4.172 / **4.482** W, mean 4.273 W. The last block contains a background burst of about +0.3 W.
- Core 0.755 W; GFX 0.0005 W.

**The arithmetic:**

- SoC/uncore = 4.273 − 0.755 − 0.0005 = **3.52 W** ✓
- Rest-of-system = 9.112 − 4.230 (the package measured *during the `anchor_bat` blocks*) = **4.88 W** ✓
- Small blemish: the package figure in the breakdown and the one used for rest-of-system come from different blocks, so the parts sum to 9.15 W, not 9.11 W. Negligible.

**Interpretation corrections:**

- **"CPU cores 0.76 W: healthy." [Questionable framing; my alternative is PLAUSIBLE, not proven]**
  - When idle, the cores mostly use their deepest state, `C3_ACPI`. That is `MWAIT 0x60`, a *request* for C10 (see `/sys/devices/system/cpu/cpu0/cpuidle/state3/desc`); the core itself drops to its deepest core state, and the package may then go to PC10 if nothing else blocks it.
  - Since boot, `C3_ACPI` accounts for **87–97% of idle time** on cpu0 / 4 / 8 / 15. The first draft's "about 99%" was not supported.
  - My reasoning: with the cores power-gated most of the time, 0.75 W in the "core" RAPL domain is high. On chips where package C8/C10 works, idle core-domain power is usually much lower, because shared logic on the compute tile can also power down.
  - So 0.75 W is **plausibly part of the same leak** (package stuck at PC2). I cannot show from these logs where the 0.75 W goes; re-measure it after any fix.
- **"Pkg%pc2 = 63.83%" at idle: [UNVERIFIED].**
  - This turbostat one-shot (the `sudo turbostat -q -S -i 2 -n 1` visible in the journal) was never saved to a file.
  - If it is right, the package was in PC0 (fully awake) about 36% of the time while CPU busy was 0.14%. That would point to uncore or DMA activity, not to the cores.
  - Re-measure it and save the raw output.
- **"Idle" was not a controlled idle.** No process list exists for the calibration window. During the 30% YouTube run, konsole (1.77% CPU), `ssh` (31 wakeups/s), `agy` (0.89%) and `gpclient` (0.42%) were running; they were lower but present in the other runs. Define an idle protocol (§6.0).

### 2.5 RAPL domains: [CONFIRMED], one item [WRONG]

- `energy_uj` deltas, wrap handling with `max_energy_range_uj`, and the 0–300 W sanity filter are all fine.
- The RAPL **"uncore"** domain (`intel-rapl:0:1`) is the GPU (PP1) on client chips. It matches turbostat `GFXWatt` exactly ✓. The label "Uncore / iGPU" is correct.
- **`psys` reads 0.38 W constantly** while the battery delivers 9–15 W, and turbostat `SysWatt` is identical. Platform-power measurement is not wired on this board, so ignore psys entirely. It is recorded but unused; just don't start trusting it.
- `RAMWatt = 0`: there is no DRAM RAPL domain, so DRAM really is inside "rest-of-system" ✓.
- Rest-of-system per sample = an instantaneous gauge V×I minus a 2-second RAPL average. Individual samples are misaligned in time, but 30-minute means are fine.

### 2.6 Monitor self-overhead: core [CONFIRMED]; wall [NOT RESOLVED]

**CPU-core domain.** I re-fit the raw `full_cal` blocks: ΔP versus sampling rate, with anchors subtracted.

- Result: **36–37 mJ/sample**, intercept ≈ 0 (−0.3 to +1.3 mW), **R² = 0.990–0.995**, which predicts **18–19 mW at 2 s**. The spread comes from two ways of subtracting the anchors (all blocks vs the eight `freq_*` blocks with interpolated anchors).
- Your figures were 36.3 mJ, R² 0.991 and 18.9 mW. ✓
- But `quick_cal` does **not** reproduce it (R² ≈ 0.1–0.2, depending on the method), so the evidence rests on `full_cal` alone.

**Package domain.**

- R² is 0.17 (full) and 0.22 (quick), and the 95% confidence interval for the slope includes zero.
- Six of the eight non-anchor conditions show a **negative** ΔPkg. A real overhead cannot be negative; the noise is background bursts.
- The final `anchor_sleep` (4.482 W) contains one such burst. Because `calibrate.py` interpolates linearly between anchors (`interpolate_anchor`), that burst drags every round-2 delta down. That is why `freq_2s` and `freq_5s` show about −250 mW in round 2.

**Wall battery.**

- Per-block battery means range from 8.55 to 9.44 W under nominally identical conditions.
- The *same* condition differs by up to **0.73 W** between rounds: `no_procs_2s` was 8.546 W in round 1 and 9.278 W in round 2.
- The "+56.6 mW" for `freq_2s` is two blocks (+61 and +52 mW) that happen to agree.
- The same table shows `minimal_2s` (the *cheapest* mode) at **+262 mW** and `no_procs_2s` at **−200 mW**. `quick_cal` shows `freq_2s` at **+364 mW**.
- The wall model's intercept is −71 mW, a negative constant overhead, which is non-physical. To be fair, the wall model as a whole has R² = 0.78, and the fast rates do show a wall increase: about +0.28 W at 1 s and +0.32 W at 0.5 s. So sampling faster than 2 s clearly costs something. At 2 s the effect is lost in the noise.
- **Conclusion:** at 2 s, wall overhead is **not resolved** by this design. The correct statement is "below about 0.3 W at the wall; the core-domain cost is about 19 mW".

**Observer effects the calibration cannot see.** These matter more after the fixes.

1. **Disk writes.**
   - `samples.jsonl` and `metrics.csv` are `flush()`ed every 2 s into the page cache of the NVMe-backed btrfs; writeback and btrfs commits follow.
   - During the runs the NVMe saw writes in **39–46% of 2-second samples**. Firefox is probably the biggest writer, but the monitor adds to it.
   - Once you are trying to keep the NVMe in PS3/PS4 (and its LTR high), the monitor's own writes can keep it awake.
   - **Fix:** write logs to `/dev/shm` (RAM) and copy them at the end, or use `--outdir /dev/shm/...`.
2. **SMIs (System Management Interrupts).**
   - turbostat reports `SMI = 16.1` per 2-second interval in all three runs.
   - In turbostat's summary row, `smi_count` is **summed** over CPUs. The monitor runs `turbostat -q -S`, which prints only that summary row. In the v7.3.10 source, `compute_average()` divides `tsc` and `aperf` by the CPU count but not `smi_count` (`average.threads->smi_count += t->smi_count`). On Intel client chips an SMI is normally delivered to all CPUs, so each of the 16 counts it.
   - So this is about **one SMI every 2 s, which is exactly one per sample**.
   - **[SPECULATION]** One of the monitor's firmware-backed reads might trigger the SMI. Each sample reads the `qc71_laptop` EC mode and fan/PWM, the ACPI thermal zone (`acpitz`, which runs firmware code that usually reads the EC), and the two `spd5118` DIMM sensors over SMBus. It could equally be a periodic firmware SMI unrelated to the monitor. Each SMI freezes all cores briefly. Test in §6, step 0.4.
3. **Calibration was done with the package stuck in PC2.** Each monitor wake will cost more once PC10 works, because every wake is then a full exit and re-entry of the deepest state. **Re-calibrate after any fix**, or sample at 10 s.
4. turbostat itself sends inter-processor interrupts to all 16 CPUs every interval. This is small, and it is already included in the measured core cost.
5. **[NEW, CONFIRMED-SOURCE; effect UNVERIFIED] The monitor sends the SSD a command every sample.**
   - `powermon.py` reads `temp1_input` of the `nvme` hwmon device every sample (`"temp_nvme_c": hw_temp(nvme_hw, "temp1_input")`).
   - In v7.3.10 `drivers/nvme/host/hwmon.c`, every such read calls `nvme_hwmon_get_smart_log()`, i.e. `nvme_get_log(... NVME_LOG_SMART ...)`: an admin command to the drive, with no caching.
   - APST only moves the drive to PS3 after **2,000 ms** of idleness, and the monitor polls every **2 s**.
   - If this drive counts an admin command as activity (drives differ, and I could not verify it for the SM2268XT2), **no monitored run could ever have shown the SSD in PS3**, whatever the kernel settings.
   - It also makes any "the NVMe LTR stays at 4,096 ns" observation suspect if `powermon` was running at the time.
   - **Fix:** read the NVMe temperature every 60 s or not at all, and never run `powermon` during the NVMe tests in §6 Step 5.

### 2.7 Itemised `powermon.py` / `analyze.py` defects and misreadings

| # | Item | Effect | Fix |
|---|---|---|---|
| 1 | PSR sleep % comes from `perf_counter`, which is always 0 here; the status key was also renamed to `Source PSR/PanelReplay status` | Tables print **0.0%** as if measured | Print `N/A`; parse the new key; use `DEEP_SLEEP` sampling as a proxy |
| 2 | Coulomb average (start − end `charge_now`) | ±2 W per 30 min | Step-timing or regression |
| 3 | gt1 MHz mean (32 / 25 / 9 MHz) | Meaningless: `rps_act_freq_mhz` reads 0 while the media GT is in RC6 (its P90 is 0) | Use RC6% and turbostat `SAMMHz` (≈354–382 MHz while active) |
| 4 | `--notes` kept the literal `<CODEC>` / `<PUT_CODEC_HERE>` | Codec unknown (probably AV1 or VP9 in hardware, given gt1 RC6 ≈ 97% and "RDD Process" ≈ 3%) | Record YouTube "Stats for nerds" and Firefox `about:support` media info |
| 5 | USB inventory skipped the **AX211 Bluetooth (8087:0033)** because it has no product string | Cosmetic; it is runtime-suspended | Fall back to VID:PID |
| 6 | turbostat `SMI` column read as a rate | Looks like 8/s; really ≈0.5/s | Divide the summary SMI by the CPU count |
| 7 | Flag "Ethernet active 99.9% (control=on)" | True, but control=on is not the cause (§3.2c) | Re-word |
| 8 | Per-IRQ means use top-N lists per sample | Underestimates IRQs that drop out of the list; totals are fine | Diff the full `/proc/interrupts` at start and end |
| 9 | turbostat line versus sample alignment (asynchronous reader, latest line wins) | Can lag one interval, or duplicate or skip a line; fine for means | Optional: timestamp turbostat lines |
| 10 | IRQ 35 (touchpad: `i2c_designware.1`) "cleared" by a 3-second test | During the runs IRQ 35 shows bursts of hundreds up to **≈ 4,200–4,300 interrupts/s** in **12.7% / 11.2% / 4.8%** of samples (30 / 65 / 100% runs). This pattern fits touchpad use during the runs. Not a leak, but a protocol deviation | Hands-off runs |
| 11 | NVMe temperature read every sample | Each read is a SMART admin command to the SSD (item 5 above); it may keep the drive out of PS3 | Read it every 60 s, or drop it |

---

## 3. Q2: Challenging the `pmc_core` diagnosis

### 3.1 Is the SOUTHPORT mapping right? Index numbers [CONFIRMED-SOURCE]; device-to-port mapping [LIKELY]

- **Which PMC is which.** `drivers/platform/x86/intel/pmc/arl.c` has `arl_h_pmc_list = {PMC_IDX_MAIN, PMC_IDX_IOE}`. The main PMC uses `mtl_socm_reg_map` (SoC tile) and the IOE PMC uses `mtl_ioep_reg_map` (I/O-extender tile). So **PMC0 = SoC tile, PMC1 = IOE tile.**
- **Index numbering.** `mtl_socm_ltr_show_map` has 28 entries, indices 0–27: `SOUTHPORT_B` = 1, `IOE_PMC` = 25, `CURRENT_PLATFORM` = 26, `AGGREGATED_SYSTEM` = 27. PMC1 entries continue from 28, and `SOUTHPORT_E` is the 14th entry of `mtl_ioep_ltr_show_map`, so its index is 28 + 13 = **41**. That is exactly what your `ltr_show` printed ✓.
- **Raw LTR decoding** (value in bits 9:0, scale in bits 12:10, "requirement" in bit 15):
  - `0x8841`: scale 2 (×1024 ns) × 65 = **66,560 ns** ✓
  - `0x84c0`: scale 1 (×32 ns) × 192 = **6,144 ns** ✓
  - `0x8480`: scale 1 (×32 ns) × 128 = **4,096 ns** ✓
- **Topology, live:**
  - `/sys/devices/pci0000:00/0000:00:1c.0/0000:2c:00.0` → Ethernet
  - `…/0000:00:1c.5/0000:2d:00.0` → SD reader
  - `…/0000:00:06.0/0000:01:00.0` → NVMe
- **Root-port numbers [CONFIRMED-DATA].**
  - The saved `lspci` (`snapshot_start.json`) shows `00:1c.0` → `LnkCap: Port #5`, `00:1c.5` → `Port #6` and `00:06.0` → `Port #11`.
  - The live ACPI names agree: `\_SB_.PC00.RP05` (Ethernet `2c:00.0` sits under it), `RP06` (SD reader) and `RP11` (NVMe).
- **Which SOUTHPORT holds RP5/RP6 [LIKELY].**
  - Intel names these PCIe controllers SOUTHPORT_A, B, C, …, and each controller usually serves four root ports, so B = RP5–8.
  - That convention is consistent with what you see, but I found no public Arrow Lake-H document that confirms it.
  - `00:1c.0` being RP5 rather than RP1 fits Intel's "function swap" (when RP1–4 are disabled, the BIOS gives function 0 to the first enabled port so the device is still found). That is a plausible explanation, not a verified one.
- **NVMe ↔ `PMC1:SOUTHPORT_E` [LIKELY].**
  - This follows by elimination. The NVMe is the only active PCIe device that can be on the IOE tile: the Thunderbolt root port `00:07.0` is in D3cold with nothing connected.
  - SPE is PMC1's only non-zero LTR.
  - Step 2a (ignore index 41) tests it directly.
- **Not determinable from your logs:** *which* device on SOUTHPORT_B sends 66,560 ns. SPB reports the minimum across RP5–8, so it could be the Ethernet, the SD reader, or both. Unbinding a driver does **not** reliably separate them (the function stays in D0, and its last LTR may persist). The clean test is to re-enable Ethernet ASPM (Step 3b) and watch whether SPB changes.

### 3.2 What the previous analysis got wrong or overstated

#### (a) Ethernet parent port [WRONG in POWER_NOTES §3.C.1]

The notes say "parent root port `0000:00:1c.5` is also `control=on`". The Ethernet's parent is `00:1c.0`, which is `control=auto`. `00:1c.5` (`control=on`) is the SD reader's parent. `checks.md` got this right; `POWER_NOTES.md` did not.

#### (b) Why ASPM is off on the Ethernet link [WRONG cause]: the driver, not the BIOS or the hardware

From `drivers/net/ethernet/stmicro/stmmac/dwmac-motorcomm.c`, in the probe function:

```c
	/*
	 * Some PCIe addons cards based on YT6801 don't deliver MSI(X) with ASPM
	 * enabled. Sadly there isn't a reliable way to read out OEM of the
	 * card, so let's disable L1 state unconditionally for safety.
	 */
	ret = pci_disable_link_state(pdev, PCIE_LINK_STATE_L1);
```

- `pci_disable_link_state()` (in `drivers/pci/pcie/aspm.c`) adds L1 **and** all L1 substates to `link->aspm_disable` (via `pci_calc_aspm_disable_mask()`). That is why your `lspci` shows `ASPM Disabled` together with `L1SubCtl1: PCI-PM_L1.2- PCI-PM_L1.1- ASPM_L1.2- ASPM_L1.1-`, and why the live sysfs files read `l1_aspm=0 l1_1_aspm=0 l1_2_aspm=0 l1_1_pcipm=0 l1_2_pcipm=0`. Only `clkpm=1` survives.
- **PCI-PM L1.x is disabled too.** That is the variant used when a device is in D3hot. So even when the NIC is suspended (e.g. during s2idle), the link can at best idle in **L1.0**, unless the firmware removes power from the root port (D3cold).
  - In L1.0 the link keeps its reference clock request asserted. L1.2 is the state that lets the clock and the PHY power down.
  - **The link has no L0s either:** the device's `LnkCap` advertises only `ASPM L1`, and sysfs shows no `l0s_aspm` file. So in D0 this link sits in full-power **L0** all the time.
  - **D3cold caveat [UNVERIFIED]:** `RP05` has ACPI power resources (`power_resources_D3hot` → `LNXPOWER:01`), so the firmware *can* cut its power. If it does during s2idle, the L1 disable would not matter there. Your logs cannot tell; §6 Step 1b tests it.
- **It can be undone live, for this device only.** `aspm_attr_store_common()` (writing `1` to `/sys/bus/pci/devices/0000:2c:00.0/link/l1_aspm`, etc.) clears bits from `link->aspm_disable` and then applies `policy_to_aspm_state()`. Under `policy=default` that means `link->aspm_default`, which is the state the **BIOS** left at boot, before the driver loaded.
  - If the BIOS enabled L1/L1.2 on this port (likely, since it did on the NVMe and SD links), the sysfs writes bring it back.
  - Writing `1` to any substate file (e.g. `l1_2_aspm`) also clears the L1 disable. Writing `0` to `l1_aspm` disables the substates too (both are in `aspm_attr_store_common()`).
  - If a sysfs read-back still shows 0, the BIOS default lacked it. Then the global policy `powersupersave` plus the same sysfs writes would be needed (§6, step 3b).
- **A global policy change alone will *not* override the driver.** `pcie_config_aspm_link()` always removes `link->aspm_disable`. Only the per-device sysfs write clears it.
- **The driver authors' concern is real, but it concerns add-in cards.** If it bites a soldered-down YT6801, the symptom would be lost interrupts, which means Ethernet stalling or "transmit queue timed out" **while a cable is connected and in use**. It does not risk data on disk. Test with a cable (§6, step 3b).

#### (c) "`power/control=auto` will let them sleep and wake on demand" [WRONG]: all four are no-ops

- **Ethernet `2c:00.0`:**
  - Live state: `enp44s0 DOWN <NO-CARRIER,BROADCAST,MULTICAST,UP>`. The interface is **administratively UP**: NetworkManager keeps it up waiting for a cable (`nmcli`: state 20, *unavailable*, managed, autoconnect).
  - `stmmac_open()` calls `pm_runtime_resume_and_get()` and only `stmmac_release()` puts it back.
  - `dwmac-motorcomm` registers `.pm = &stmmac_simple_pm_ops`, which `stmmac_main.c` defines as `DEFINE_SIMPLE_DEV_PM_OPS(stmmac_simple_pm_ops, stmmac_suspend, stmmac_resume)`. That covers **system sleep only, with no runtime-PM callbacks**. That alone would *not* block runtime D3: the PCI core suspends devices without a runtime callback too.
  - **The decisive point:** the driver never drops the PCI core's probe-time reference.
    - `local_pci_probe()` calls `pm_runtime_get_sync()` and says drivers that support runtime PM "should call pm_runtime_put_noidle()".
    - `__stmmac_dvr_probe()` only does a balanced `pm_runtime_get_noresume()` / `pm_runtime_put()` pair, so the core's reference stays.
  - Net effect: **while the driver is bound, runtime D3 cannot happen, whatever `control` says**, even with the interface down.
  - Also, the PHY is polled (`irq=POLL` in dmesg), i.e. phylib reads it over MDIO every second while the interface is up. That is small, but it is a periodic wakeup.
- **SD reader `2d:00.0`:**
  - `const struct sdhci_pci_fixes sdhci_gl9767` sets **no `.allow_runtime_pm`**. In this file only GL9763E sets `.allow_runtime_pm = true`.
  - Without it, `sdhci_pci_runtime_pm_allow()` (which calls `pm_runtime_put_noidle()`) is never called, so the probe reference stays and `control=auto` does nothing.
  - On the other hand, ASPM L1, L1.1 and L1.2 are all enabled on the SD link (live sysfs, `lspci`). The driver also turns the chip's vendor "low power negotiation" mode back on at the end of every clock change, including clock-off (`gl9767_set_low_power_negotiation(pdev, true)` in `sdhci_gl9767_set_clock()`). That mode is what TUXEDO's 2024 fix restored to get S0ix on the same chip (§4.2).
  - So with no card inserted, the SD link is *allowed* to idle in L1.2 even though the function stays in D0. Whether it actually does is unverified, so the SD reader may or may not be a blocker.
- **SD root port `00:1c.5`:**
  - dmesg: `pcieport 0000:00:1c.5: pciehp: Slot #5 … HotPlug+ Surprise+`, and `/sys/bus/pci/slots/5 → 0000:2d:00`. It is a **PCIe hot-plug slot**. [SPECULATION] It may be there for SD Express cards, which appear as PCIe devices; I have no evidence for the reason.
  - On x86, `pci_bridge_d3_possible()` returns false for natively handled hot-plug ports, unless the platform vouches for D3 (`platform_pci_bridge_d3()`), the port is Thunderbolt, or `pcie_port_pm=force` is set. `pcieport` only calls `pm_runtime_allow()` when that function returns true, which matches `control=on` here.
  - Writing `auto` would do nothing useful. Its child (the SD reader) never runtime-suspends, so the port cannot either. Even if the child did, `pcie_port_runtime_suspend()` returns `-EBUSY` when `bridge_d3` is false.
- **NVMe `01:00.0`:** `nvme-pci` implements no runtime PM. The SSD's power is managed by APST (inside the drive) and ASPM (on the link). `control=on` is normal and harmless.

#### (d) The PS4 mechanism [WRONG]: `default_ps_max_latency_us` is not what excludes PS4

From `drivers/nvme/host/core.c`, `nvme_configure_apst()`:

```c
		exit_latency_us = (u64)le32_to_cpu(ctrl->psd[state].exit_lat);
		if (exit_latency_us > ctrl->ps_max_latency_us)
			continue;

		total_latency_us = exit_latency_us +
			le32_to_cpu(ctrl->psd[state].entry_lat);
		...
		if (apst_primary_timeout_ms && apst_primary_latency_tol_us) {
			if (!nvme_apst_get_transition_time(total_latency_us,
					&transition_ms, &last_lt_index))
				continue;
```

and `nvme_apst_get_transition_time()`:

```c
	if (total_latency <= apst_primary_latency_tol_us) {      /* 15000 */
		if (*last_index == 1) return false;
		*last_index = 1; *transition_time = apst_primary_timeout_ms;   /* 100 ms */
		return true;
	}
	if (apst_secondary_timeout_ms &&
		total_latency <= apst_secondary_latency_tol_us) {     /* 100000 */
		if (*last_index <= 2) return false;
		*last_index = 2; *transition_time = apst_secondary_timeout_ms; /* 2000 ms */
		return true;
	}
	return false;
```

Walking the loop on your drive, deepest state first:

- **PS4:** exit latency 100,000 µs is **not greater than** `ps_max_latency_us` (100,000), so it passes the first gate. Then total = 50,000 + 100,000 = 150,000 µs, which is above the secondary tolerance (100,000), so it is **rejected here**.
- **PS3:** total = 10,000 + 50,000 = 60,000 µs, which is within the secondary tolerance. It becomes the target after 2000 ms. That is exactly your observed table (`Entry[0..2]: ITPT=2000 ms → ITPS=3`).

Consequences:

- **Raising `nvme_core.default_ps_max_latency_us` to ≥150000 would change nothing** for PS4.
- **The correct knob is `nvme_core.apst_secondary_latency_tol_us` ≥ 150000.** It is writable at runtime (0644, verified live). The table is rebuilt when the controller resets or resumes, or immediately when you write a *different* value to `/sys/class/nvme/nvme0/power/pm_qos_latency_tolerance_us`. `nvme_set_latency_tolerance()` calls `nvme_configure_apst()` whenever the value changes.
- **What the new table would look like:** the algorithm allows only one entry per tolerance band. With the secondary tolerance at 150,000, PS4 takes the "secondary" slot, and **PS3 is then skipped** because the slot is already used. The table becomes PS0–PS3 → **PS4 after 2 s**, and PS3 is never used autonomously.
- **Latency cost:** the declared worst-case wake goes from 50 ms (PS3) to **100 ms** (PS4). Real drives often wake faster than declared, so measure it (§6, step 5c).
- **Power gain is not declared:** the drive's own table gives **mp = 0.30 W for both PS3 and PS4**. Any benefit would have to come from a different LTR or link behaviour in PS4, and that must be measured, not assumed.

#### (e) "In PS3 the SSD still advertises LTR = 4,096 ns" [UNVERIFIED]

- **The PMC shows the last LTR message received** from that port, at one moment. Nothing records what state the drive was in at that moment.
- **The drive was not idle much.** NVMe writes appeared in 39–46% of 2-second samples during the runs, and APST only enters PS3 after 2 s of complete idleness. On top of that, `powermon` sent a SMART admin command every 2 s (§2.6, item 5).
- **The `Power State (PS): 0` read-back cannot settle it.** To answer the command the controller has to process it. And the Power Management feature is where the host *sets* a power state; whether this drive also shows autonomous APST transitions there, I could not verify. Treat the read-back as uninformative either way.
- **Not checked yet:** the BIOS-programmed **LTR Max Snoop / No-Snoop Latency** registers in the drive's LTR capability. They cap what the drive may report, and only a root `lspci -vvv` shows them (§6, step 5a).
- **[SPECULATION]** DRAM-less drives that use HMB (this one has a 64 MiB host memory buffer) look up their mapping tables in *your* RAM. Such a drive might keep a low LTR so those lookups stay fast, and if so PS4 might not change it either. I found no source for this; it is only a reason to measure before assuming.

#### (f) "These two are the exact culprits blocking PC3–PC10" [OVERSTATED]

They are the two LTR sources visible in your excerpt. But:

1. During the 97-minute s2idle, every LTR except the ME's was ignored (SOUTHPORT_B and SOUTHPORT_E included), and the chip **still never reached PC10** (§5.1). So the blocker is something other than these two LTRs: very probably not an LTR at all, since the ME's LTR read 0 when awake.
2. The proposed fixes for both were wrong or no-ops (items c and d above).

The LTR hypothesis is still worth testing, but **directly**, with `pmc_core`'s own `ltr_ignore` switch (§6, step 2).

#### (g) "PC3–PC10 = 0 since boot" [CONFIRMED-DATA]

- `package_cstate_show` in all six run snapshots shows only C2 increasing; C3/C6/C7/C8/C9/C10 are all 0.
- Caveat: on Meteor/Arrow Lake the kernel's perf driver exposes only PC2, PC3, PC6, PC8 and PC10 (`arch/x86/events/intel/cstate.c`: `INTEL_ARROWLAKE_H` → `adl_cstates`). So PC7 and PC9 reading 0 means nothing. **PC3/PC6/PC8/PC10 reading 0 is the real signal.**
- The LPIT counters at 16:05 (CPU = 0, system = 0) cover the suspend period as well.
- `checks.md` was captured at about 15:59, *after* the suspend and resume. That doesn't invalidate it, but note it.

#### (h) A hint in your own excerpt that was not used

`PMC1:PCIE_DEEP_PM_REQ_STS = 1` (the IOE-tile PCIe, i.e. the NVMe side, *is* requesting deep power management) versus `PMC0:PCIE_DEEP_PM_REQ_STS = 0` (the SoC-tile PCIe, i.e. Ethernet and SD, is not). Combined with (b), this points at the **SoC-tile ports, and especially the Ethernet link that never leaves L0 while in D0**, as the more likely blocker. [PLAUSIBLE] Caveat: Intel does not document this status bit publicly. "1 = this PCIe side asks for / allows deep PM" is my reading of its name, not a documented meaning.

#### (i) "PC8/PC10: microsecond wake" (POWER_NOTES, DICTIONARY) [WRONG]

The firmware `_CST` reports `C3_ACPI` (MWAIT 0x60 = C10) with **1,048 µs exit latency** and 3,144 µs target residency (`/sys/devices/system/cpu/cpu0/cpuidle/state3/{latency,residency}`). So the firmware declares about 1 ms as the worst case for waking from the deepest state. Humans cannot perceive that, but it is not microseconds.

### 3.3 Other possible blockers (CNVI, TCSS, ACE, NPK, SBR, DISP_VNN, ME, XHCI): what can and cannot be said

`checks.md` saved only excerpts ("key flags", "non-zero entries"). The full `substate_requirements`, `substate_live_status_registers`, `pch_ip_power_gating_status` and full `ltr_show` were not saved, so **I cannot rule these in or out from your logs.** What the excerpts and live sysfs do show:

| Block | Evidence | Verdict |
|---|---|---|
| CNVi Wi-Fi | `CNVI_D3_STS=0` while associated (normal); CNV LTR not among non-zero entries; `iw` power save on | Not a blocker at runtime; normal |
| XHCI / USB | Reported asleep in excerpt; live: webcam, both Genesys hubs and the AX211 Bluetooth are all `auto` + `suspended`; all four root hubs suspended | Clean |
| LPSS / I2C, HD-Audio, SPA / SPC / SPD | Asleep in excerpt | Clean (audio is active only while playing) |
| NPU `00:0b.0` | `auto`, suspended | Clean |
| GNA `00:08.0` | Forced to D3hot by `pmc_core`'s Arrow Lake-H fixup (`arl.c: arl_h_d3_fixup()`; dmesg `pci 0000:00:08.0: Setting to D3hot` at boot and on resume) | Clean |
| Thunderbolt `00:0d.2` / TBT root port `00:07.0` | Root port in D3cold. The NHI controller was runtime-suspended 98% of uptime (briefly active when sampled; 15 s autosuspend) | Clean |
| Display | PSR2 `DEEP_SLEEP` on a static screen ✓ | Clean |
| ME (`mei_me 00:16.0`) | PCI function runtime-suspended. ME LTR (index 6) was **0** in the awake excerpt (not among non-zero entries). Note: the ME LTR is the one LTR `pmc_core` does **not** ignore during suspend. ME power-gate status is not in the excerpt | Probably fine; **confirm with the full dump** |
| TCSS / ACE / NPK / SBR / DISP_VNN | Not in excerpt | **Unknown**; need full dump |

The decisive tool is the PMC's own S0ix report (§6, step 1). It names what was not ready.

---

## 4. Q3: Hidden pitfalls before testing

### 4.1 Facts from the kernel source, and what they mean for each change

| Change | Source-level fact | Real risk | Undo |
|---|---|---|---|
| Ethernet: re-enable ASPM L1 / L1.1 / L1.2 via sysfs | Driver disabled it on purpose: "Some PCIe addons cards based on YT6801 don't deliver MSI(X) with ASPM enabled" | If it affects this board: Ethernet stops receiving interrupts while in use (stall / tx timeout). **No storage risk.** Unplugged, there is nothing to lose | `echo 0 > …/link/l1_aspm` (also clears substates); reboot clears everything |
| Ethernet: `power/control=auto` | Probe-time runtime-PM reference never dropped (decisive); interface also held UP by NM | None, but **it will not do anything** | `echo on` |
| Ethernet: driver unbind (diagnostic) | Removes `enp44s0`. **But** the L1 disable is stored in the *link* and survives unbinding. An unbound function stays in D0, and during system suspend the PCI core does not put an unbound device into D3 (`pci_pm_suspend_noirq()`: `if (!pm) … goto set_unknown`). The root port could still runtime-suspend, but only if every D3 condition holds (`pci_dev_check_d3cold()`) | Ethernet unavailable until rebind. **Results can be falsely negative**, so it is not used as the main isolation test anymore | `echo 0000:2c:00.0 > /sys/bus/pci/drivers/dwmac-motorcomm/bind` |
| SD: `power/control=auto` | GL9767 does not opt in to runtime PM | None, but it will not do anything | `echo on` |
| SD root port `00:1c.5`: `auto` | Hot-plug slot: kernel refuses D3 (`-EBUSY`) | None, but it will not do anything | `echo on` |
| NVMe: enable PS4 (`apst_secondary_latency_tol_us=150000`) | No quirk for `2646:5028` (NV3) in 7.3.10. **But two older Silicon Motion–based Kingston drives carry `NVME_QUIRK_NO_DEEPEST_PS`**: `2646:2262` (KC2000, SM2262) and `2646:2263` (A2000, SM2263). The A2000 quirk was added after drives "stopped working" in the deepest state (per the 2021 patch the web research found). I found no NV3 / SM2268XT2 reports either way | Deepest-state problems on Silicon Motion–based Kingston drives have precedent: the controller fails to wake → `nvme nvme0: controller is down; will reset` → I/O errors → btrfs may switch to read-only. Plus up to 100 ms declared wake. **Have a current backup; watch `journalctl -kf`** | Write `100000` to both the parameter and `pm_qos_latency_tolerance_us` (**not** `auto`, which means "no limit" in the nvme driver); reboot also restores |
| NVMe: `default_ps_max_latency_us ≥ 150000` | Gate is exit latency only (§3.2d) | None. **Useless for PS4** | n/a |
| `pmc_core` `ltr_ignore` (diagnostic) | Same mechanism the kernel uses for every device except the ME during suspend (`pmc_core_ltr_ignore_all()`) | Ignoring a device's latency request lets the chip sleep deeper than it asked for: extra latency on the next NVMe I/O (sub-ms), possible glitches for real-time devices if you ignore their index. Keep tests short; don't ignore audio (`HD_AUDIO`) or `CNV` | `echo <idx> > ltr_restore`; reboot clears |
| `warn_on_s0ix_failures=Y` (diagnostic) | Logging only | None | `echo N` |
| Global `pcie_aspm.policy=powersupersave` | Enables every link state that is supported and not explicitly disabled. **Does not override the Ethernet driver's disable** | All other links are already at L1.2, so in practice it affects only links the BIOS left off. Low risk, but global | `echo default > /sys/module/pcie_aspm/parameters/policy` |

Two more facts:

- **The NVMe's `simple_suspend` comes from the BIOS, not from a drive quirk, but it is a suspect for the s2idle drain. [NEW, LEAD]**
  - dmesg says `platform quirk: setting simple suspend`. In v7.3.10 that comes from `acpi_storage_d3()`: the firmware sets the "StorageD3Enable" property, asking the OS to shut the SSD down and put it into D3 during s2idle instead of keeping it in D0 at its deepest NVMe power state. That is the documented Modern-Standby method.
  - **However**, the same file shows this choice can cost energy on this family of boards. `check_vendor_combination_bug()` contains, for `vendor == 0x2646 && (device == 0x2263 || device == 0x500f)` (Kingston A2000 and NV1): "Exclude some Kingston NV1 and A2000 devices from NVME_QUIRK_SIMPLE_SUSPEND. Do a full suspend to save a lot of energy with s2idle sleep on some TUXEDO platforms." It is gated by DMI board names such as `NS5X_NS7XAU`.
  - TUXEDO and Slimbook both use Tongfang-family boards, but your NV3 (`2646:5028`) and your board are not in that list.
  - **One-boot test (Step 7b):** booting once with `nvme.noacpi=1` (parameter `noacpi`, 0444, "disable acpi bios quirks"; currently `N`) skips the `acpi_storage_d3()` check, so the driver uses its full suspend path instead. It is set at the GRUB menu for one boot only, and nothing is written to disk.
- **`spd5118` resume error.** In the journal at 15:11:53: `spd5118 16-0050` and `16-0052`: `Failed to write b = 0: -6`, then `spd5118_resume … returns -6`. That is the DDR5 modules' SPD/temperature hubs refusing a write. It counts as `failed_resume: 1` in `suspend_stats`, and the error is reported only at resume time, so it very probably neither blocks suspend nor costs power. Cosmetic as far as I can tell.

### 4.2 Reports from the web (bugs, mailing lists, forums)

**Where this comes from.** A separate web-research subagent ran for about 18 minutes and returned a report. I did not copy it blindly; each item is labelled:

- **[RE-FETCHED]:** I had the page fetched again and the quote checked.
- **[SOURCE-CHECKED]:** the claim is about kernel code, and I confirmed it in v7.3.10.
- **[REPORTED]:** from the research report only; not independently re-checked.
- **[CORRECTED]:** the research report was wrong, and I fixed it.

**Motorcomm YT6801 Ethernet**

- **[RE-FETCHED] TUXEDO FAQ, InfinityBook Pro 14 Gen9 Intel**, <https://www.tuxedocomputers.com/en/FAQ-TUXEDO-InfinityBook-Pro-14-Gen9-Intel.tuxedo>, block "Update 05.11.2025":
  - Exact wording: "it turns out that the mainline driver causes significantly increased power consumption during suspend on Intel-based devices."
  - Also: "we at TUXEDO have decided to temporarily switch back to the DKMS driver on affected devices." It lists the InfinityBook Pro Gen9/Gen10 and some InfinityBook Max / Stellaris models; AMD devices on kernel ≥ 7.0 keep the mainline driver.
  - **This is the strongest outside evidence that the mainline YT6801 driver hurts s2idle on Intel laptops like yours.** It does not say *why*. The driver's unconditional L1 disable (§3.2b) is the obvious candidate, but that is my inference.
- **[SOURCE-CHECKED]** The L1 disable is in your 7.3.10 `dwmac-motorcomm.c` probe, with the "PCIe addons cards … don't deliver MSI(X) with ASPM enabled" comment.
  - [REPORTED] The research says it came with the driver's mainline introduction (author Yao Zi, early 2026), tested on a desktop with add-in cards. The only hazard it documents is lost MSI interrupts on add-in cards; I found no report of an onboard laptop YT6801 failing with L1 enabled.
- **[RE-FETCHED] LKML thread "dwmac-motorcomm: RX dies after long s2idle, only wrapper SYS_RESET recovers"**, <https://lore.jethome.com/lkml/apSDPwF49Z1Zd0kJ@pie/>:
  - The fetched message is a reply by Yao Zi (30 Aug 2026) to a report by Giuseppe Nespolino (12 Aug 2026). Receive stops working after a long s2idle (one case: 18 min on AC), and only a reset recovers it. The page gives no hardware model or kernel version.
  - Relevance: a known resume issue with this driver. Watch for it in Step 1b / Step 7: if Ethernet RX is dead after resume, that is this bug, not your ASPM change.
- **[REPORTED]** Wake-on-LAN-from-S5 commits for this driver were merged in December 2026, probably after 7.3. Your 7.3.10 driver writes `OOB_WOL_CTRL_DIS` during normal operation.
- **[REPORTED]** On the older out-of-tree YT6801 driver, a PCI maintainer objected to it writing ASPM bits directly. [Not applicable to Fedora's in-tree driver]

**Genesys GL9767 SD reader**

- **[RE-FETCHED] TUXEDO 2024 S0ix fix for GL9767**, <https://lkml.indiana.edu/hypermail/linux/kernel/2410.2/02177.html>:
  - The fetched page is "[RFC PATCH v2 1/1] mmc: sdhci-pci-gli: fix x86/S0ix SoCs suspend for GL9767" (Georg Gottleuber, 17 Oct 2024). It reports S0ix reached and suspend power of about **1.2 W instead of about 6 W** on the TUXEDO InfinityBook Pro Gen9 Intel.
  - **[CORRECTED]** The research report gave this URL the title "GL9767: Fix low power mode on the set clock function". That title is not on the page; the fix probably landed in a different form.
  - **[SOURCE-CHECKED]** In your 7.3.10, `sdhci_gl9767_set_clock()` re-enables the chip's low-power-negotiation mode on every clock change, including clock-off. So some form of the fix is present, and the SD reader is less likely to be the s2idle blocker than it was on 2024 kernels.
- **[SOURCE-CHECKED]** The GL9767 fixes struct has no `allow_runtime_pm`, so no runtime PM (§3.2c). Unlike GL9750/GL9755, it has no special L1.2 or AER workaround either.
- **[CORRECTED]** The research report said a November 2026 GL9767 UHS-II wake-up fix is "probably not in 7.3". It **is** in your 7.3.10: `sdhci_gl9767_uhs2_wait_wakeup()` is called in `set_clock`, with the comment "Low power negotiation during UHS-II wakeup makes MMIO read all-ones". It concerns card detection, not power.

**Kingston NV3 (SM2268XT2) / APST**

- **[SOURCE-CHECKED]** The research independently reached the same PS4 conclusion as §3.2(d): the gate is `apst_secondary_latency_tol_us`, not `default_ps_max_latency_us`.
- **[REPORTED]** No Linux reports were found, in either direction, of NV3 / SM2268XT2 APST hangs, resets or data loss. No information was found on whether this controller raises its LTR in PS3 or PS4. Absence of evidence is not evidence of safety.
- **[REPORTED]** A 2025 patch adding per-controller APST sysfs controls was not merged, so module parameters remain the only knobs.
- **[REPORTED]** Precedent that a small NVMe LTR can block deep package states on Intel: kernel bugzilla 215832 (Seagate FireCuda 530).

**Arrow Lake-H / Meteor Lake S0ix**

- **[SOURCE-CHECKED]** `pkgc_ltr_blocker_show` and `pkgc_blocker_residency_show` exist in 7.3.10 `core.c`, but only when the platform defines `pc_guid`. `arl.c` does not, so these files will **not** appear on your machine. The same goes for `s0ix_blocker` (no `s0ix_blocker_maps` for ARL-H).
- **[SOURCE-CHECKED]** `intel_idle` has no native Arrow Lake-H table, hence the `C1_ACPI` / `C2_ACPI` / `C3_ACPI` states built from the firmware tables (§5.6).
- **[SOURCE-CHECKED]** Perf exposes only PC2/3/6/8/10 on ARL-H (§3.2g).
- **[REPORTED]** Arrow Lake-H/U NPU PCI ID fix (kernel 6.15, so present in 7.3): with the wrong ID the NPU was never put in D3, which blocked S0ix. On your machine the NPU `00:0b.0` is runtime-suspended in D3hot (live), and `arl.c`'s fixup lists `0x7d1d`, which matches your NPU's device ID.
- **[REPORTED]** A 2020 report found that ignoring `SOUTHPORT_A` via `ltr_ignore` let a system reach deep idle, and an Intel reply in that thread says "The SOUTHPORTs are the PCIe root ports". This supports the SOUTHPORT ↔ root-port reading; no document maps the letters on ARL-H.
- **[REPORTED, different distribution]** CachyOS issue #1026 (ASUS Zephyrus G16, Core Ultra 9 285H, kernel 7.2): S0ix never reached; the same `PMC0:PCIE_DEEP_PM_REQ_STS 0` / `PMC1 … 1` pattern as yours; no root cause. That machine also logged "ACPI FADT declares the system doesn't support PCIe ASPM". **Yours does not:** I checked this boot's journal; there is no such line, and `_OSC` grants the OS control of ASPM and LTR. Useful as a comparison only.
- **[REPORTED]** No Slimbook, TUXEDO or XMG Arrow Lake-H reports about PC10 were found.

**Net effect on this audit:** the web evidence strengthens the Ethernet hypothesis (TUXEDO's Intel-specific suspend finding), weakens the SD-reader hypothesis (the 2024 S0ix fix is present in your kernel), and leaves NVMe PS4 unsupported either way.

---

## 5. Q4: Leaks you may have missed

### 5.1 s2idle suspend never reaches S0ix or PC10 [NEW, CONFIRMED-DATA; probably the biggest real-world battery loss]

**Timeline (journal):**

- 13:35:05 lid closed; 13:35:08 `PM: suspend entry (s2idle)`.
- 15:11:53 resume (`Lid opened`), so 1 h 36 min 45 s asleep.

**Evidence of no deep sleep:**

- `/sys/power/suspend_stats/`: `success=1`, **`last_hw_sleep=0`, `total_hw_sleep=0`**. The hardware never entered its low-power sleep (SLP_S0).
- `/sys/devices/system/cpu/cpuidle/low_power_idle_cpu_residency_us = 0` and `low_power_idle_system_residency_us = 0`. These are the ACPI LPIT counters for package C10 and for S0ix, since boot, **including the suspend**.

**Why this matters for the diagnosis:**

- `/sys/module/intel_pmc_core/parameters/ltr_ignore_all_suspend = Y`. In the v7.3.10 source, `pmc_core_suspend()` (a late system-sleep callback, so it runs for s2idle) calls `pmc_core_ltr_ignore_all()`.
  - That sets the ignore bit for every LTR index on both PMCs, then **un-ignores index 6 (ME)** on purpose (comment: ignoring ME "is blocking platforms with ADL PCH to get to deeper S0ix substate").
  - Arrow Lake-H's suspend hook `cnl_suspend()` additionally ignores index 3 (GBE, Intel's own LAN, which you don't have).
  - So during that suspend **SOUTHPORT_B and SOUTHPORT_E were ignored**, and the chip still did not reach PC10.
- Also during s2idle: the NVMe was shut down and placed in D3 (simple suspend); NetworkManager deactivated Wi-Fi at 13:35:05 ("sleep requested"); the Ethernet and SD reader went through system suspend.
- **So the blocker is not one of the two LTRs.** It is very probably not an LTR at all: the only LTR left active was the ME's, which read 0 when awake. Strongly suggested; proving it needs Step 1.
- **Suspects, in order of evidence:**
  1. The **Ethernet link with L1 and all substates force-disabled** (§3.2b), backed by TUXEDO's report about the mainline YT6801 driver and Intel suspend power (§4.2). In D3hot the link can only sit in L1.0, which keeps its clock request asserted, unless the firmware powers RP05 off (D3cold; unknown).
  2. The **NVMe simple-suspend path** (§4.1, "Two more facts").
  3. Whatever the PMC's own report names (§6, Step 1).

**Cost (UPower history over D-Bus):**

*(Recomputed in the verification pass; the first draft's "4% ≈ 2.5 W" was wrong.)*

- **Raw history** (integer percent; UPower logs the time each new value is first seen, on a ~30 s poll):

  | Time | Percent | Note |
  |---|---:|---|
  | 13:28:29 | 51% | awake |
  | 13:32:29 | 50% | awake |
  | 13:35:08 | n/a | suspend entry |
  | 15:11:53 | 46% | resume (first reading, probably stale) |
  | 15:11:58 | 45% | 5 s later |
  | 15:16:03 | 44% | awake |
  | 15:21:33 | 43% | awake |

- **Each percent here is exactly one 64 mAh gauge step** (`charge_full` = 6,400,000 µAh). So 50% → 45% is five step boundaries crossed: 13:32:29 is roughly *at* the 50% boundary, and 15:11:58 is at, or at most ~0.2% below, the 45% boundary. (The next step came 4 min 5 s later, at awake power.)
- **Drop over 13:32:29 → 15:11:58: ≈ 5.0–5.3% ≈ 4.95–5.3 Wh** (1% ≈ 0.99 Wh at ~15.5 V).
- **Minus the awake part before the lid closed:** 2 min 39 s (13:32:29 → 13:35:08) at an estimated 9–15 W ≈ 0.4–0.66 Wh.
- **Suspended energy ≈ 4.3–4.9 Wh over 1.6125 h ≈ 2.6–3.1 W.** Allowing ±30 s of poll timing at each end widens this only slightly.
- **For comparison:**
  - Before the suspend, during the 100% brightness video run, 1% took 4:00–4:31 min (≈ 13–15 W, matching the measured 14.7 W).
  - After resume, with this audit running, 1% took 4:00–5:31 min (≈ 11–15 W).
- **Working S0ix suspends typically draw well under 1 W.** I have no measured figure for this exact model, so take that as a general expectation, not a promise.
- **An 8-hour night with the lid closed costs about 21–25 Wh now (≈ 21–25% of the 99 Wh battery), versus a few Wh if S0ix worked.** For "battery life like the LG Gram", this may matter as much as active-use power.

### 5.2 The package is stuck, and the core domain shows it too

- Core domain 0.75 W at idle, while the cores spend most of their idle time (87–97%) in their deepest state (§2.4).
- Uncore clock at 1500 MHz (`UncMHz`) throughout the video runs. No idle turbostat data was saved, so I can't say what it does at idle.
- PC0 about 36% at idle (if the unsaved turbostat line is right).
- All three are consistent with the chip-wide (uncore) part of the processor never powering down. [PLAUSIBLE]

### 5.3 Video playback adds +2.0 W outside the package

- Rest-of-system at 30% brightness: idle 4.88 W → YouTube **6.86 W** (+1.98 W).
- Package: 4.27 W → 5.39 W (+1.12 W, of which SoC ≈ +0.33 W, core +0.42 W, GFX +0.37 W).
- Candidates for the +2 W: DRAM busy (scanout at 60 Hz without PSR, plus decode traffic; on Intel client chips DRAM normally enters self-refresh only in package C3 or deeper, so with the package capped at PC2 it probably never does), the Wi-Fi radio active, the **speaker amplifier** (YouTube audio was playing), the panel/TCON no longer in PSR, the fan, and voltage-regulator losses.
- These are part of the workload, not leaks. But DRAM self-refresh improves when package C-states work, and you can test the audio share by muting or using headphones.

### 5.4 About one SMI every 2 seconds

See §2.6(2). Check whether it disappears when `powermon` is not running (§6, step 0.4). If it is caused by the monitor's firmware-backed reads (EC, ACPI thermal zone, SMBus DIMM sensors), sample those less often (e.g. every 30 s). If it persists without the monitor, it is firmware, which is outside your control but worth knowing.

### 5.5 Fan duty cycle

- Fan active 77.0 / 84.4 / 91.8% of samples. Ten-percent slices swing between about 1100 and 1850 RPM, a typical on/off-near-threshold pattern.
- The theory that the 3.5 W SoC leak keeps the chassis just above the fan-on threshold is plausible. [UNVERIFIED]
- Leave the EC alone until the leaks are fixed, then re-observe.

### 5.6 The CPU idle driver uses firmware tables (not a leak, but worth knowing)

- `intel_idle` runs on ACPI `_CST`: `C1_ACPI` (MWAIT 0x0), `C2_ACPI` (MWAIT 0x21, 127 µs), `C3_ACPI` (MWAIT 0x60, **1048 µs**). There is no native Arrow Lake-H table in 7.3.10's `intel_idle_ids[]` (among recent client chips only Meteor Lake-L and Panther Lake-L have one).
- The cores use the deepest state for most idle time (87–97% since boot). That is a request for C10; the package is what fails to follow.
- The cpuidle "above" counter for C3 is high (2.58 M of 3.38 M entries woke before the 3.1 ms target residency). The `menu` governor often picks C3 and gets woken early.
- This is a later tuning question (e.g. trying the `teo` governor), not a leak. Leave it.

### 5.7 i915 vs xe

`i915` is bound (55 users in `lsmod`), which is what this kernel picks by default for this GPU. `xe` is loaded but bound to nothing, so it costs no power. Switching drivers is not a leak fix; don't.

### 5.8 Background software during "baseline" runs

From the run summaries (30% run; the other runs show the same processes at lower levels, e.g. konsole 1.36% and 0.30%):

- `konsole` 1.77% CPU: a terminal redrawing; probably an agent spinner, since `--quiet` was set. That is my guess.
- `ssh` 31 wakeups/s.
- `agy` 0.89% CPU (two `agy --dangerously-skip-permissions` processes were still running at the time of the audit).
- `gpclient` (GlobalProtect VPN client) 0.42% CPU. It was not running at the time of the audit.

Together, maybe 0.1–0.4 W plus extra compositor work. For baselines, close them, or at least keep them identical across A/B runs.

### 5.9 YouTube content and bitrate

- Wi-Fi RX averaged 105 / 107 / 65 KB/s ≈ **0.86 / 0.88 / 0.53 Mbit/s**. YouTube 1080p60 is typically somewhere around 2–6 Mbit/s (AV1 at the low end, VP9 higher). That is a rough general figure, not measured here.
- So either the video is low-motion, or YouTube served a lower quality, or the run-3 content differed.
- Use the **same video**, fixed quality, and record codec, resolution, fps and bitrate from "Stats for nerds".

### 5.10 NVMe write activity

- About 145–225 KB/s average writes, with writes in 39–46% of 2-second samples.
- The source is probably mostly Firefox (cache, session store, SQLite), plus journald and the monitor's own log flushes. No per-process I/O was recorded, so that split is a guess.
- On top of the writes, the monitor sends a SMART admin command every sample (§2.6, item 5).
- For idle tests close Firefox. For the video workload it is part of the load, but it limits how often the SSD can drop into PS3/PS4.

### 5.11 DDR5

There are two memory modules: 2 × 16384 MB at 5600 MT/s (from the run snapshot), with `spd5118` hubs at SMBus 0x50 and 0x52 (journal). DRAM power hides inside rest-of-system (no DRAM RAPL). Its self-refresh savings depend on deep package C-states, so expect part of the gain from fixing PC states to show up in rest-of-system, not only in RAPL.

### 5.12 Already clean (agree with your audit)

PSR2 (static desktop), hardware video decode, idle iGPU (RC6 ≈ 100%), USB (all suspended, Bluetooth device suspended and soft-blocked), NPU (D3hot), Thunderbolt (root port D3cold, controller suspended 98% of uptime), audio at idle, Wi-Fi power save, keyboard backlight off.

---

## 6. Q5: The recommended test plan, one change at a time, all reversible

**Order of the plan:** zero-change diagnostics first. Then the suspect with the most evidence and the lowest risk (Ethernet). Then the SD reader. NVMe last, because it carries the most risk for data and latency and has the least evidence. Every step comes with an **undo** line, and a **reboot undoes all of them**, because nothing here is persistent.

### 6.0 Preparation (once)

**Plain English:** make the test conditions boring and identical, and keep the measuring tools from disturbing what they measure.

1. **Root shell once:** run `sudo -i`, so each command doesn't add a `sudo` log line (logs are disk writes).
2. **Logs in RAM:** `mkdir -p /dev/shm/ps && cd /dev/shm/ps`. Copy the results to `~/powershock/logs/` at the very end.
3. **Idle protocol:** on battery; brightness 30% (raw 57601); 60 Hz; Wi-Fi connected; Bluetooth soft-blocked. Close Firefox, `agy`, extra terminals and the VPN client. **Don't run `powermon`** during these steps: it sends the SSD a command every 2 s and may cause the SMIs (§2.6). Leave one terminal with a **static** prompt. **Hands off** the touchpad and keyboard. Wait 2 minutes before every measurement.
4. **<serial> 60-second C-state measurement** (lighter than `powermon`):

   ```bash
   turbostat -q -S --show Busy%,Pkg%pc2,Pkg%pc3,Pkg%pc6,Pkg%pc8,Pk%pc10,PkgWatt,CorWatt,GFXWatt,SMI -i 10 -n 6 2>&1 | tee -a cstates.txt
   ```

5. **<serial> LTR snapshot:**

   ```bash
   grep -E 'PMC0:SOUTHPORT_B|PMC0:IOE_PMC|PMC1:SOUTHPORT_E' /sys/kernel/debug/pmc_core/ltr_show | tee -a ltr.txt
   ```

### Step 0: capture the full raw state (no change)

**Plain English:** save the complete reports the chip's power manager gives, not excerpts, so nothing has to be taken on trust later.

```bash
for f in ltr_show substate_requirements substate_live_status_registers substate_status_registers \
         pch_ip_power_gating_status package_cstate_show slp_s0_residency_usec substate_residencies lpm_latch_mode; do
  cat /sys/kernel/debug/pmc_core/$f > pmc_$f.txt 2>&1; done
for d in 00:06.0 01:00.0 00:1c.0 2c:00.0 00:1c.5 2d:00.0; do lspci -vvv -s $d > lspci_${d/:/_}.txt; done
nvme id-ctrl /dev/nvme0 -H > nvme_idctrl.txt; nvme get-feature /dev/nvme0 -f 0x0c -H > nvme_apst_before.txt
grep . /sys/power/suspend_stats/* /sys/devices/system/cpu/cpuidle/low_power_idle_* > suspend_stats.txt
```

- **0.1** In `lspci_01_00.0.txt`, `lspci_2c_00.0.txt` and `lspci_2d_00.0.txt`, read the `Latency Tolerance Reporting` block (`Max snoop latency`, `Max no snoop latency`) and `DevCtl2: … LTR+`. These are the BIOS-set ceilings for what each device may report. If a ceiling is tiny, that alone explains a tiny LTR.
- **0.2** Read `pmc_substate_requirements.txt` against `pmc_substate_live_status_registers.txt`. Every requirement that shows "Required" for the deepest substate but whose live status is 0 is a candidate blocker: the CNVI, TCSS, ACE, NPK, SBR, DISP_VNN, ME and XHCI items you asked about.
- **0.3** Take one <serial> C-state measurement plus an LTR snapshot (the baseline).
- **0.4** The SMI check: run the C-state measurement **without** `powermon` running and look at `SMI`. Divide by 16 for SMIs per interval. About 0 means the 0.5/s seen in the runs was caused by the monitor.

### Step 1: ask the power manager why suspend failed (diagnostic, no lasting change)

**Plain English:** turn on the kernel's built-in "why didn't we reach deep sleep?" report, suspend for 90 seconds, and read the report.

```bash
echo Y > /sys/module/intel_pmc_core/parameters/warn_on_s0ix_failures
cat /sys/kernel/debug/pmc_core/package_cstate_show > s1_pc_before.txt
rtcwake -m freeze -s 90          # s2idle for 90 s, the RTC wakes it up
journalctl -k --since "-5 min" > s1_kernel.txt
cat /sys/kernel/debug/pmc_core/package_cstate_show > s1_pc_after.txt
cat /sys/kernel/debug/pmc_core/substate_status_registers > s1_substate_status.txt
grep . /sys/power/suspend_stats/last_hw_sleep /sys/devices/system/cpu/cpuidle/low_power_idle_*
echo N > /sys/module/intel_pmc_core/parameters/warn_on_s0ix_failures    # undo
```

**What to look for in `s1_kernel.txt`:**

These outcomes follow `pmc_core_resume_common()` in v7.3.10:

- **`CPU did not enter Package C10!!!`**, followed by "Prev / Current … cnt" lines for each package C-state: the deepest package C-state counter did not move during the suspend. The driver stops there and prints **no** IP-block list. That matches the LPIT counter of 0. Go to step 1b.
- **`CPU did not enter SLP_S0!!!`** followed by a list of status bits: PC10 worked, but S0ix did not, and the list names the blocks that were not ready.
- **Nothing printed:** S0ix worked (the driver only prints on failure). `last_hw_sleep` should then be > 0.

**Risk:** a normal suspend and resume. The cosmetic `spd5118` resume message will appear again.

#### Step 1b: the same suspend with the Ethernet link's power saving switched back on

*(Rewritten in the verification pass. The first draft unbound the driver instead, but an unbound device is never put into D3 during suspend, and the L1 disable survives unbinding, so that test could wrongly clear the Ethernet.)*

**Plain English:** the Ethernet driver forbids its PCIe connection to doze. Allow it again for this one device, with the driver still loaded, suspend for 90 s, and see whether the chip now reaches deep sleep. With no cable plugged in there is no traffic, so the driver's worry (lost interrupts during traffic) cannot bite here.

```bash
cd /sys/bus/pci/devices/0000:2c:00.0/link
echo 1 > l1_aspm; echo 1 > l1_1_aspm; echo 1 > l1_2_aspm; echo 1 > l1_1_pcipm; echo 1 > l1_2_pcipm
grep . *          # all l1_* should now read 1; if l1_aspm still reads 0, see the note under Step 3b
cd /dev/shm/ps
cat /sys/kernel/debug/pmc_core/package_cstate_show > s1b_pc_before.txt
echo Y > /sys/module/intel_pmc_core/parameters/warn_on_s0ix_failures
rtcwake -m freeze -s 90; journalctl -k --since "-5 min" > s1b_kernel.txt
cat /sys/kernel/debug/pmc_core/package_cstate_show > s1b_pc_after.txt
grep . /sys/power/suspend_stats/last_hw_sleep /sys/devices/system/cpu/cpuidle/low_power_idle_*
# undo:
echo N > /sys/module/intel_pmc_core/parameters/warn_on_s0ix_failures
echo 0 > /sys/bus/pci/devices/0000:2c:00.0/link/l1_aspm      # also switches the L1 substates off again
```

- **If `last_hw_sleep` > 0 now (or the C10 counter moved):** the Ethernet link was the blocker (or the first of several). Go to Step 3b to check that Ethernet still works with a cable while this is on.
- **If PC10 now works but SLP_S0 still fails:** progress. Read the block list the kernel printed.
- **If nothing changed:** the Ethernet link is not the (only) blocker. Next leads: the NVMe suspend mode (Step 7b) and the PMC report from Step 1.
- **Known unrelated issue:** if Ethernet *receive* is dead after a long suspend, that matches the open "RX dies after long s2idle" report for this driver (§4.2), not necessarily your change.

### Step 2: LTR bisection while awake (diagnostic)

**Plain English:** tell the power manager to ignore one device's "wake me fast" request at a time. If deep sleep appears, that request was the blocker. This changes no device, just the power manager's bookkeeping, and it is the same thing the kernel already does to every device except the ME during suspend.

Do this on a quiet idle desktop (§6.0). Each test takes 60 s, then undo.

```bash
# 2a: ignore the NVMe port (PMC1:SOUTHPORT_E, index 41)
echo 41 > /sys/kernel/debug/pmc_core/ltr_ignore; grep '^41' /sys/kernel/debug/pmc_core/ltr_show   # LTR_IGNORE: 1
#      measure (§6.0 #4) ... then:
echo 41 > /sys/kernel/debug/pmc_core/ltr_restore
# 2b: ignore SOUTHPORT_B (Ethernet + SD, index 1)
echo 1 > /sys/kernel/debug/pmc_core/ltr_ignore;  # measure ... then:
echo 1 > /sys/kernel/debug/pmc_core/ltr_restore
# 2c: both (add 25 = PMC0:IOE_PMC if 41 alone does not clear the IOE aggregate)
echo 1 > /sys/kernel/debug/pmc_core/ltr_ignore; echo 41 > /sys/kernel/debug/pmc_core/ltr_ignore
#      measure ... then restore both (and 25 if used)
```

**How to read it:**

| Result | Meaning | Next |
|---|---|---|
| PC8/PC10 appear in 2a | NVMe's LTR is the binding constraint | Step 5 |
| PC8/PC10 appear in 2b | Ethernet or SD | Steps 3 and 4 |
| Only in 2c | Both needed (original hypothesis partly right) | Steps 3, 4 and 5 |
| **Nothing, even in 2c** | **LTR is not the (only) blocker**: link states or clock requests, e.g. the Ethernet L1 disable | Step 3b (Ethernet ASPM) |

The index arithmetic was checked against `pmc_core_send_ltr_ignore()` in v7.3.10. Index 41 → PMC1 bit 41 − (25 + 2) − 1 = 13 = `SOUTHPORT_E`. Index 1 → PMC0 bit 1 = `SOUTHPORT_B`. Index 25 → PMC0 bit 25 = `IOE_PMC` (PMC0 accepts bits 0–25).

**Risk:** while 41 is ignored, the first disk access after idle may be a fraction of a millisecond slower. Keep heavy I/O away during the test. Don't ignore audio or CNV indices.

### Step 3: Ethernet (one sub-step at a time)

#### 3a (optional, may be inconclusive): unbind the driver while awake

```bash
echo 0000:2c:00.0 > /sys/bus/pci/drivers/dwmac-motorcomm/unbind
echo auto > /sys/bus/pci/devices/0000:2c:00.0/power/control
sleep 5; cat /sys/bus/pci/devices/0000:00:1c.0/power/runtime_status    # suspended = root port powered down
# measure (C-states + LTR snapshot)
# undo:
echo on > /sys/bus/pci/devices/0000:2c:00.0/power/control
echo 0000:2c:00.0 > /sys/bus/pci/drivers/dwmac-motorcomm/bind           # enp44s0 returns; NM picks it up
```

- **If the root port reads `suspended` and `SOUTHPORT_B` drops and PC states appear:** the Ethernet is the awake-idle blocker.
- **Anything else is inconclusive.** The unbound function stays in D0, the L1 disable is still stored on the link, and its last LTR may persist. A "no change" here does **not** clear the Ethernet, and it does **not** prove the SD reader sends the 66,560 ns. Step 3b is the cleaner test.

#### 3b: re-enable ASPM on the Ethernet link only (candidate real fix; keeps Ethernet plug-and-play)

**Plain English:** let the Ethernet's PCIe connection doze when idle, as every other link on this laptop already does. The driver switched that off because some add-in cards lose interrupts with it. We switch it back on for this one device and test whether the network still works.

```bash
cd /sys/bus/pci/devices/0000:2c:00.0/link
echo 1 > l1_aspm; cat l1_aspm                # must read 1 (see note)
echo 1 > l1_1_aspm; echo 1 > l1_2_aspm; echo 1 > l1_1_pcipm; echo 1 > l1_2_pcipm
grep . *                                      # expect clkpm=1 and all l1_* = 1
lspci -vv -s 2c:00.0 | grep -E 'LnkCtl:|L1SubCtl1'
# measure (idle C-states + LTR snapshot), then the real-use check WITH a cable:
#   ping -c 100 -i 0.2 <your router>;  a large download;  journalctl -kf  (watch for "transmit queue" / "timed out")
# undo:
echo 0 > /sys/bus/pci/devices/0000:2c:00.0/link/l1_aspm   # also turns the L1 substates off
```

**What to expect while awake:** with ASPM on, the link may still use only L1.1, not L1.2. The spec only lets a link enter L1.2 when the device's reported LTR is at least `LTR1.2_Threshold` (116,736 ns here). If `SOUTHPORT_B`'s 66,560 ns comes from the NIC, that is below the threshold. During suspend (Step 1b) the device is in D3hot, where the PCI-PM L1.2 substate applies instead.

**Note:** if `l1_aspm` still reads 0 after writing 1, the BIOS's boot-time default did not include L1 for this port. Then:

```bash
echo powersupersave > /sys/module/pcie_aspm/parameters/policy
# ... and repeat the sysfs writes above
# undo:
echo default > /sys/module/pcie_aspm/parameters/policy
```

That policy is global, but every other link is already at L1.2, so effectively only this link changes.

#### 3c: does "UP, waiting for a cable" matter? (diagnostic only)

```bash
nmcli device set enp44s0 managed no; ip link set enp44s0 down     # measure
nmcli device set enp44s0 managed yes                              # undo; NM brings it back up
```

This stops the NIC's DMA and the 1-second PHY polling. Don't keep it as a fix, because a cable plugged in later would not auto-connect, which breaks your "wake on demand" requirement. It only tells you how much the idle-but-up state costs.

#### 3d: `power/control=auto` with the driver bound (expected no-op; documents §3.2c)

```bash
echo auto > /sys/bus/pci/devices/0000:2c:00.0/power/control
sleep 10; cat /sys/bus/pci/devices/0000:2c:00.0/power/runtime_status   # expect: active
echo on > /sys/bus/pci/devices/0000:2c:00.0/power/control             # undo
```

### Step 4: SD reader

- **4a:** `echo auto > /sys/bus/pci/devices/0000:2d:00.0/power/control`; after 10 s `runtime_status` is expected to read `active` (no-op; GL9767 doesn't opt in). Undo with `echo on`.
- **4b (diagnostic):** `echo 0000:2d:00.0 > /sys/bus/pci/drivers/sdhci-pci/unbind`, then the LTR snapshot and C-state measurement. If `SOUTHPORT_B` changes, the 66,560 ns very likely came from the SD controller. If it does not change, that is inconclusive (an unbound function stays in D0 and its last LTR may persist). Undo with `echo 0000:2d:00.0 > /sys/bus/pci/drivers/sdhci-pci/bind`.
- If the SD reader turns out to matter, there is no built-in runtime-PM switch for GL9767. Options would be a kernel patch adding `.allow_runtime_pm` (upstream discussion needed) or leaving the driver unbound when not needed. Decide only after the data.

### Step 5: NVMe (last)

#### 5a: read the BIOS LTR ceilings

From step 0.1. If `Max snoop latency` on `01:00.0` is ≤ 4,096 ns, the drive is *forced* to report small values. That would be a BIOS issue, not the drive.

#### 5b: does the drive ever raise its LTR when idle? (no change)

```bash
for i in $(seq 60); do printf '%s ' "$(date +%T)"; grep 'PMC1:SOUTHPORT_E' /sys/kernel/debug/pmc_core/ltr_show | grep -o 'Snoop(ns): [0-9]*' | tail -1; sleep 1; done
#   in a second root shell, once, midway:  dd if=/dev/nvme0n1 of=/dev/null bs=1M count=64 iflag=direct
```

Make sure `powermon` is **not** running: its per-sample SSD temperature read is itself an NVMe command (§2.6, item 5). Close Firefox too, so the drive actually gets quiet stretches longer than 2 s.

- **If the value rises above 116,736 ns during quiet stretches:** the drive already relaxes its LTR in PS3. It is not the awake-idle blocker, and **PS4 is unnecessary.**
- **If it is stuck at 4,096 ns:** either the drive never reaches PS3, or PS3 keeps a small LTR. Go to 5c and 5d.

#### 5c: measure today's wake-up latency (no change)

```bash
for i in $(seq 8); do sleep 6; t0=$(date +%s%N); dd if=/dev/nvme0n1 of=/dev/null bs=4k count=1 skip=$((RANDOM*997)) iflag=direct status=none; t1=$(date +%s%N); echo "$(( (t1-t0)/1000 )) us"; done
```

This reads one random uncached 4 KiB block after 6 s of quiet, i.e. after the drive has had time to doze. It shows what "waking the SSD" costs you today. The figure includes starting `dd` (roughly a millisecond), so compare before and after rather than reading it as an absolute number. `skip` stays below ~134 GB, inside the 500 GB drive.

#### 5d: enable PS4 live (reversible; only if 5b says the LTR is stuck)

**Plain English:** let the SSD use its deepest nap after 2 s of quiet, in case that is the state in which it stops demanding instant service. Linux skips that nap by default because the drive says it can take up to 0.15 s to enter and leave it.

```bash
nvme get-feature /dev/nvme0 -f 0x0c -H > nvme_apst_before_5d.txt
echo 150000 > /sys/module/nvme_core/parameters/apst_secondary_latency_tol_us
echo 150000 > /sys/class/nvme/nvme0/power/pm_qos_latency_tolerance_us      # this rebuilds the APST table now
nvme get-feature /dev/nvme0 -f 0x0c -H > nvme_apst_after_5d.txt          # expect ITPS=4 (after 2000 ms) in entries 0-3
# repeat 5b (LTR), 5c (wake latency), and the C-state measurement; keep `journalctl -kf` open for nvme resets
# undo (exactly as before; do NOT write "auto"):
echo 100000 > /sys/module/nvme_core/parameters/apst_secondary_latency_tol_us
echo 100000 > /sys/class/nvme/nvme0/power/pm_qos_latency_tolerance_us
```

**Decide with numbers:**

- Keep it only if (a) the NVMe LTR rises and/or PC states appear, **and** (b) the wake latency from 5c stays imperceptible to you (single-digit to low tens of ms).
- Abort at the first `nvme … reset` / `timeout` message.
- **Do this with a fresh backup.** Two older Silicon Motion–based Kingston drives needed `NO_DEEPEST_PS` (§4.1).

### Step 6: measure the winners properly (power, A/B)

1. For each change that survived (say Ethernet ASPM, and maybe PS4), run **idle** and **YouTube** in an ABBA order: baseline, change, change, baseline. Use the same battery range (e.g. 80→60%), the same video at fixed quality with the codec recorded, logs in `/dev/shm`, and a 10 s interval or turbostat-only for idle.
2. Report watts with an honest uncertainty: per-run <serial> error from 2-minute block means, plus the ±0.3 W wall noise floor shown by your calibration.
3. Re-run the self-overhead calibration in the *fixed* state (§2.6, item 3).

### Step 7: re-test suspend

Repeat step 1 (90-second `rtcwake`) with the winning changes applied. The success criteria are `last_hw_sleep > 0` and `low_power_idle_system_residency_us` increasing. Then do one real overnight lid-close and read the UPower history.

#### Step 7b (only if suspend still fails after Step 1b): the NVMe's suspend mode, for one boot only

**Plain English:** your BIOS asks Linux to switch the SSD fully off during sleep ("simple suspend"). On some very similar TUXEDO laptops with Kingston drives, the kernel deliberately does the opposite, keeping the drive on in its deepest nap, because that saved a lot of energy during sleep (§4.1). We try that for **one boot only**, without changing any file.

1. Reboot. In the GRUB menu, highlight the Fedora entry and press `e`.
2. At the end of the line starting with `linux`, add a space and `nvme.noacpi=1`. Press `Ctrl-X` to boot.
3. Check: `dmesg | grep -i 'simple suspend'` should print **nothing** now, and `cat /sys/module/nvme/parameters/noacpi` should print `Y`.
4. Run Step 1 (the 90-second `rtcwake` suspend) and compare `last_hw_sleep`, the LPIT counters and the PMC message.
5. **Undo:** just reboot normally. The edit was never saved.

**Risk:** this overrides a firmware request. Most likely outcome: no difference, or better sleep. Possible bad outcome: the SSD fails to resume properly (watch `journalctl -k` for nvme resets or timeouts after resume). Have a current backup, and don't do this before the safer steps. Source facts: in v7.3.10 `nvme/host/pci.c`, `noacpi` ("disable acpi bios quirks", 0444) skips the `acpi_storage_d3()` check that currently sets `NVME_QUIRK_SIMPLE_SUSPEND`.

### Step 8 (only after all of the above): making it permanent

This is **not** part of this plan. When you get there: a udev rule for the Ethernet ASPM sysfs writes, `nvme_core.apst_secondary_latency_tol_us=150000` via `modprobe.d` or the kernel command line (only if step 5d earned it), or a `tuned` profile snippet. Each can be undone by deleting one file.

### What not to do

- Don't set `nvme_core.default_ps_max_latency_us` alone to "unlock PS4": it doesn't (§3.2d).
- Don't write `auto` to `pm_qos_latency_tolerance_us`: in the nvme driver it means "no latency limit".
- Don't use `pcie_aspm=force` on the kernel command line. It overrides firmware safety decisions globally, and it still wouldn't clear the driver's per-device disable.
- Don't blanket-apply `powertop --auto-tune`. Its writes are mostly no-ops here (§3.2c) and they muddy one-change-at-a-time testing.
- Don't touch `no_turbo`, the EC profile, `custom_tdp` or Wi-Fi power settings while hunting leaks. Those are performance trade-offs, not leaks.

---

## 7. Line-by-line corrections to the existing documents

| File / place | Claim | Correction |
|---|---|---|
| POWER_NOTES header | Kernel `7.3.9-300` | Running `7.3.10-300.fc45` in all six snapshots |
| POWER_NOTES §3.C.1 | Ethernet parent root port `00:1c.5`, `control=on` | Parent is **`00:1c.0`**, `control=auto`. `00:1c.5` is the SD reader's (hot-plug slot) |
| POWER_NOTES §3.C.1 | ASPM disabled on Ethernet "despite hardware support" | Disabled **by the `dwmac-motorcomm` driver** (`pci_disable_link_state(L1)`); re-enable per device via sysfs |
| POWER_NOTES §3.C.1 | "Known on Tongfang/Slimbook/TUXEDO to leak 2–4 W" | Partly supported. TUXEDO's FAQ confirms "significantly increased power consumption during suspend on Intel-based devices" with the mainline YT6801 driver, but gives no wattage (§4.2). The "2–4 W" figure has no source. Your measured total suspend drain is ≈ 2.6–3.1 W, from all causes together |
| POWER_NOTES §3.C.2 | NVMe "`control=on`, active" as a problem | Normal: `nvme-pci` has no runtime PM; power is managed by APST + ASPM |
| POWER_NOTES §0 / DICTIONARY | PC8/PC10 "microsecond wake" | Firmware says about 1,048 µs for C10; sub-millisecond, imperceptible, not microseconds |
| POWER_NOTES §4 | "CPU Cores 0.71–0.76 W: healthy" | Plausibly part of the stuck-package symptom (§2.4); re-measure after a fix |
| POWER_NOTES §4 | Monitor "~57 mW wall" | Not resolved; below a ~0.3 W noise floor; the core cost of ~19 mW is real (`full_cal` only) |
| DICTIONARY, Runtime PM | "`control=auto` allows Linux to drop the device into D3" | Only if the **driver** supports runtime PM and releases its probe reference. GL9767, dwmac-motorcomm and nvme don't |
| DICTIONARY, `enlat`/`exlat` | "Linux only uses states whose enlat+exlat ≤ `default_ps_max_latency_us`" | `ps_max_latency_us` is compared with **exlat only**; enlat+exlat is compared with `apst_primary_latency_tol_us` (15 ms → 100 ms timeout) or `apst_secondary_latency_tol_us` (100 ms → 2 s timeout); at most one state per band |
| DICTIONARY, ASPM | "L1.2 is **required** for Intel PC8/PC10" | Overstated; deep package states need low enough LTRs and released clock requests, and L1.2 is the usual way a link gets there |
| DICTIONARY, NVMe PS | "PS3/PS4 = 0.30 W idle sleep" | Correct as *declared max* power; note both are declared 0.30 W, so there is no declared PS4 benefit |
| checks.md Check #1 | "A 4.1 µs budget makes PC3–PC10 impossible" | Plausible but untested; the suspend evidence strongly suggests a blocker other than these LTRs as well |
| checks.md Check #3 | "Smoking gun: 100 ms `default_ps_max_latency_us` excludes PS4" | Wrong mechanism (`apst_secondary_latency_tol_us`); the fix proposed would do nothing |
| checks.md Check #3 | "`PS3` still holds LTR = 4,096 ns" | Unverified (single snapshot, drive state unknown; also, `powermon` sends a SMART command every 2 s, which may keep the drive out of PS3 whenever it runs) |
| checks.md Check #5 | IRQ 35 cleared (3 s untouched) | Agreed it's the touchpad; the run data shows bursts, so the runs weren't hands-off |
| checks.md verdict | "Exact two hardware culprits" | Two *LTR sources*; the proposed fixes for both are no-ops or the wrong knob; the suspend result strongly suggests a further blocker that is not one of these LTRs |
| baseline_summary | PSR sleep 0.0% | Should be N/A (tool cannot measure it on this kernel) |
| baseline_summary | Coulomb rows | Quantisation artefact; remove |
| baseline_summary | gt1 MHz 32 / 25 / 9 | Meaningless (reads 0 in RC6); remove or replace with `SAMMHz` |
| run notes | `codec: <CODEC>` | Never filled in |

---

## 8. Suggested tool fixes (not applied; only if you want them)

- **`powermon.py`:**
  - PSR → `N/A` when the perf counter is constant 0; parse `Source PSR/PanelReplay status`.
  - Drop the Coulomb average, or implement step-timing.
  - Divide turbostat `SMI` by the CPU count.
  - Default `--outdir` to `/dev/shm`, copying at the end.
  - **Read the NVMe temperature every 60 s or not at all.** Each read is a SMART admin command to the SSD (§2.6, item 5).
  - Make the other firmware-backed reads (qc71 EC/fan, `acpitz`, `spd5118`) optional or slower (every 30 s), to test the SMI hypothesis.
  - Save the full `pmc_core` debugfs dumps in the snapshots (`ltr_show`, `substate_*`, `pch_ip_power_gating_status`) plus `suspend_stats` and the LPIT counters.
  - Record the USB VID:PID when the product string is empty.
  - Refuse to start while `--notes` still contains `<…>` placeholders.
- **`calibrate.py`:**
  - More rounds (≥4) with shorter blocks, randomised order, and median-of-blocks instead of linear anchor interpolation, which is sensitive to one burst.
  - Report confidence intervals for wall deltas and suppress negative "overheads" as "below noise".
  - Re-run after fixes.
- **`analyze.py`:**
  - Use the same (corrected or uncorrected) means for slope and intercept.
  - Add per-run block <serial> errors.
  - Flag order confounds when runs are monotonic in brightness and state of charge.

---

## 9. Glossary additions (plain English)

- **s2idle ("suspend to idle", Modern Standby):** Linux's lid-closed sleep on this laptop. The OS freezes everything and lets the chip fall into its deepest idle state. It only saves battery if the chip actually gets there.
- **S0ix / SLP_S0:** the "whole platform asleep" state the chip should reach during s2idle (and sometimes at idle with the screen off). `SLP_S0` is the signal that says "the platform is in S0ix".
- **LPIT counters** (`low_power_idle_cpu_residency_us`, `low_power_idle_system_residency_us`): firmware-provided stopwatches for (on Intel, typically) "time in package C10" and "time in S0ix" since boot. Both read 0 here.
- **`total_hw_sleep` / `last_hw_sleep`:** how long the *hardware* really slept during suspend. 0 means the laptop only *looked* asleep.
- **`ltr_ignore_all_suspend`:** a kernel default that tells the power manager to ignore every device's "wake me fast" request during suspend, **except the ME's** (kept on purpose). It is why the suspend result rules out the NVMe and SOUTHPORT_B LTRs as the suspend blocker.
- **`ltr_ignore` / `ltr_restore`:** debug switches to ignore or restore one device's LTR by its index in `ltr_show`. Diagnostic only; cleared by a reboot.
- **`warn_on_s0ix_failures`:** makes the kernel print, after resume, why deep sleep was not reached.
- **Runtime PM "usage count" (reference):** a counter of "someone still needs this device awake". The device can only power down at 0. `power/control=on` adds one reference; `auto` removes that one. But the driver can hold its own references, so `auto` is necessary, not sufficient.
- **Driver opt-in to runtime PM:** a driver must say "I can handle my device being powered down while idle" (for sdhci-pci, `.allow_runtime_pm`). GL9767's driver doesn't.
- **Hot-plug slot / `pciehp`:** a PCIe port the kernel treats as able to gain or lose a device while running. For safety, Linux won't put such ports into D3 unless the firmware says it is OK.
- **`pci_disable_link_state()`:** the call a driver uses to forbid certain link power states (here L1 and therefore L1.1/L1.2) for its device.
- **ASPM policy `default` / `aspm_default`:** "keep whatever the BIOS set at boot". The sysfs `link/*` files let you re-enable states for one device, up to that boot state.
- **L1.0 vs L1.1 vs L1.2:** increasingly deep link naps. L1.0 keeps the link's electrical circuits partly on. L1.2 turns almost everything off, including the reference clock (via the CLKREQ# signal). A device's LTR must be at least `LTR1.2_Threshold` (here 116,736 ns) to enter L1.2.
- **ASPM L1 vs PCI-PM L1:** the same nap, entered for different reasons. ASPM L1 is entered automatically when the link is idle while the device is on (D0). PCI-PM L1 is entered because the device was put into D3. The driver's disable switched off the substates for both.
- **CLKREQ#:** a wire on which a device says "I need the PCIe reference clock". If any device keeps it asserted, the chip cannot turn off the clock generators that deep package states need.
- **APST table / ITPT / ITPS:** the SSD's internal "after N ms of quiet, drop to state X" list. Linux builds it with at most one "short-latency" (≤15 ms, after 100 ms) and one "long-latency" (≤100 ms, after 2 s) target.
- **`apst_primary_latency_tol_us` / `apst_secondary_latency_tol_us`:** the 15 ms and 100 ms limits above, compared with entry + exit latency. The secondary one is what excludes PS4.
- **`pm_qos_latency_tolerance_us`:** per-device sysfs knob; for NVMe it is the live copy of `ps_max_latency_us`. Writing a new number rebuilds the APST table immediately.
- **SMI (System Management Interrupt):** a firmware interrupt that briefly stops all CPU cores so the BIOS can run hidden code (often embedded-controller access). Frequent SMIs waste a little power and add jitter.
- **MWAIT hint / `_CST`:** the code the OS hands the CPU to choose an idle depth (0x60 = "request C10" here), and the firmware table that lists the available depths and their wake latencies.
- **Fuel-gauge quantisation:** the battery reports charge in 1% steps (64 mAh). Over a short run, start-minus-end is accurate only to ±1 step.
- **Noise floor:** the smallest change your measurement can distinguish from random variation. For 45-second wall-power blocks here it is roughly ±0.3 W.
- **Observer effect:** the measuring tool changing what it measures: disk writes and SMART temperature reads waking the SSD, firmware reads possibly causing SMIs, wakeups breaking deep sleep.
- **Simple suspend (NVMe):** during s2idle the SSD is shut down and put into D3, as the BIOS requests through "StorageD3Enable". The alternative ("host-managed") keeps it powered in its deepest NVMe power state. `nvme.noacpi=1` (boot option) ignores the BIOS request.
- **D3cold / RTD3:** "really off": the firmware cuts power to a device or port (here possible via ACPI power resources on RP05/RP06/RP11). D3hot is "asleep but powered".
- **ABBA order:** run baseline, change, change, baseline, so slow drifts (battery voltage, heat soak) cancel out.
- **`/dev/shm`:** a folder that lives in RAM. Writing logs there keeps the SSD asleep.

---

## 10. Appendix: evidence

### 10.1 Commands I ran (all read-only, no root)

`find`/`cat`/`python3` over `~/powershock`; `uname -r`; `uptime`; `ip -br link`; `cat /sys/class/power_supply/BAT0/*`; `grep` over `/sys/module/{nvme_core,pcie_aspm,intel_pmc_core,intel_idle}/parameters`; `ls`/`cat` over `/sys/class/nvme/nvme0/power/`; `cat` of PCI `power/*`, `d3cold_allowed`, `power_state`, `link/*`; `readlink -f` of PCI devices; `ls /sys/bus/pci/slots`; `ethtool enp44s0`; `ethtool -i enp44s0`; `nmcli device show enp44s0`; `journalctl -k -b` / `journalctl -b` (grep); cpuidle `state*/{name,desc,latency,residency,usage,time,above,below}`; `/sys/power/suspend_stats/*`; `/sys/devices/system/cpu/cpuidle/low_power_idle_*`; `lsusb`; USB `power/*`; `rfkill`; `ps`; `gdbus call … UPower.Device.GetHistory charge`; `curl` of kernel source files from kernel.googlesource.com into a scratch folder (no personal data sent).

**Added in the verification pass:**

- `rpm -q kernel-core`; `/boot/config-7.3.10-300.fc45.x86_64` (grep); `modinfo` for the five drivers.
- `curl` of the 17 files at upstream tag `v7.3.10` (kernel.googlesource.com) and at Fedora kernel-ark tag `kernel-7.3.10-0` (GitLab API), then `cmp` of each pair: all identical.
- Live: `power/{control,runtime_status,wakeup}`, `d3cold_allowed`, `power_state` and `link/*` for the six PCI devices; `firmware_node/{path,power_resources_D0,power_resources_D3hot,real_power_state}`; cpuidle `time` for cpu0/4/8/15; Thunderbolt NHI runtime-state sampling.
- `gdbus … GetHistory charge 30000 500` (full history re-parsed); `cat /sys/class/power_supply/BAT0/{charge_full,charge_full_design,voltage_min_design}`.
- `journalctl -b` around 13:34–13:35 (NetworkManager sleep) and for the FADT/ASPM line (absent).
- Python recomputations over all three `samples.jsonl` (IRQ 35, `current_a` change rate, charge steps, fan slices, psys) and both `calibration.json` files (blocks, anchors, overhead models).
- One web-fetch subagent re-checked three web sources (§4.2).

### 10.2 Key live outputs

```text
$ ip -br link
enp44s0   DOWN   xx:xx:xx:xx:xx:xx <NO-CARRIER,BROADCAST,MULTICAST,UP>
wlp0s20f3 UP     ... <BROADCAST,MULTICAST,UP,LOWER_UP>

$ nmcli -f GENERAL.STATE,GENERAL.NM-MANAGED,GENERAL.AUTOCONNECT device show enp44s0
GENERAL.STATE: 20 (unavailable)   GENERAL.NM-MANAGED: yes   GENERAL.AUTOCONNECT: yes

PCI (live)
0000:00:06.0 pcieport  ctl=auto st=active
0000:00:1c.0 pcieport  ctl=auto st=active      <- Ethernet's parent
0000:00:1c.5 pcieport  ctl=on   st=active      <- SD reader's parent (hot-plug slot 5)
0000:01:00.0 nvme      ctl=on   st=active  link: l1_aspm=1 l1_1_aspm=1 l1_2_aspm=1 l1_1_pcipm=1 l1_2_pcipm=1
0000:2c:00.0 dwmac-motorcomm ctl=on st=active link: clkpm=1 l1_aspm=0 l1_1_aspm=0 l1_2_aspm=0 l1_1_pcipm=0 l1_2_pcipm=0
0000:2d:00.0 sdhci-pci ctl=on   st=active  link: l1_aspm=1 l1_1_aspm=1 l1_2_aspm=1 l1_1_pcipm=1 l1_2_pcipm=1
/sys/bus/pci/slots/5  -> 0000:2d:00      /sys/bus/pci/slots/12 -> 0000:02:00

dmesg (this boot)
acpi PNP0A08:00: _OSC: OS now controls [PCIeHotplug SHPCHotplug PME AER PCIeCapability LTR DPC]
pcieport 0000:00:1c.5: pciehp: Slot #5 AttnBtn- PwrCtrl- MRL- AttnInd- PwrInd- HotPlug+ Surprise+ ...
nvme 0000:01:00.0: platform quirk: setting simple suspend
nvme nvme0: allocated 64 MiB host memory buffer (16 segments).
YT8531S Gigabit Ethernet stmmac-2c00:00: attached PHY driver (..., irq=POLL)
pci 0000:00:08.0: Setting to D3hot            (GNA, PMC driver fixup)
13:35:08 PM: suspend entry (s2idle)  ...  15:11:53 PM: suspend exit
spd5118 16-0050 / 16-0052: Failed to write b = 0: -6 (resume)

/sys/power/suspend_stats: success=1 fail=0 failed_resume=1 last_failed_dev=16-0052
                          last_hw_sleep=0 total_hw_sleep=0
low_power_idle_cpu_residency_us=0   low_power_idle_system_residency_us=0
/sys/module/intel_pmc_core/parameters: ltr_ignore_all_suspend=Y  warn_on_s0ix_failures=N

nvme_core: default_ps_max_latency_us=100000 apst_primary_latency_tol_us=15000 apst_primary_timeout_ms=100
           apst_secondary_latency_tol_us=100000 apst_secondary_timeout_ms=2000 force_apst=N   (all 0644)
/sys/class/nvme/nvme0/power/pm_qos_latency_tolerance_us = 100000
NVMe PCI ID 2646:5028 (no quirk entry in v7.3.10)
/sys/module/nvme/parameters/noacpi = N

ACPI companions / power resources (verification pass)
2c:00.0 \_SB_.PC00.RP05.PXSX  (none)          00:1c.0 \_SB_.PC00.RP05  D0/D3hot: LNXPOWER:01
2d:00.0 \_SB_.PC00.RP06.PXSX  (none)          00:1c.5 \_SB_.PC00.RP06  D0/D3hot: LNXPOWER:02
01:00.0 \_SB_.PC00.RP11.PXSX  LNXPOWER:03     00:06.0 \_SB_.PC00.RP11  D0/D3hot: LNXPOWER:03
saved lspci: 00:1c.0 Port #5 | 00:1c.5 Port #6 | 00:06.0 Port #11 | 2c:00.0 LnkCap "ASPM L1" (no L0s)
00:07.0 pcieport D3cold (suspended) | 00:0b.0 intel_vpu D3hot (suspended) | 00:0d.2 thunderbolt suspended 98% of uptime

cpuidle (cpu0): POLL | C1_ACPI MWAIT 0x0 1us | C2_ACPI MWAIT 0x21 127us/381us | C3_ACPI MWAIT 0x60 1048us/3144us
                C3_ACPI usage 3,375,091, above 2,576,938

UPower charge history: 13:28:29 51% | 13:32:29 50% | [suspend 13:35:08–15:11:53] | 15:11:53 46% | 15:11:58 45%
                       | 15:16:03 44% | 15:21:33 43% | 15:27:04 42% | 15:32:04 41% | 15:36:04 40%
BAT0: charge_full = charge_full_design = 6,400,000 µAh; voltage_min_design 15.48 V
cpuidle C3_ACPI share of idle time since boot: cpu0 86.7% | cpu4 91.6% | cpu8 91.3% | cpu15 96.8%
USB: 8087:0033 AX211 BT, 2b7e:c906 webcam, 05e3:0610 / 05e3:0620 hubs -> all auto + suspended
```

### 10.3 Raw-log recomputations

- **Step-timed charge cross-check:** §2.1 table.
- **Charge step indices:**
  - 30%: samples 28 / 179 / 329 / 477 / 626 / 777
  - 65%: 58 / 198 / 338 / 478 / 612 / 743 / 877
  - 100%: 13 / 132 / 254 / 376 / 498 / 619 / 741 / 862
  - All steps are exactly 64.0 mAh.
- **turbostat run means (30 / 65 / 100%):**
  - PkgWatt 5.39 / 5.35 / 5.43; CorWatt 1.18 / 1.14 / 1.12; GFXWatt 0.37 / 0.36 / 0.43
  - SysWatt 0.38 (constant); RAMWatt 0
  - Pkg%pc2 7.7 / 7.3 / 7.8; pc3 = pc6 = pc8 = pc10 = 0; CPU%LPI = SYS%LPI = 0
  - UncMHz 1500; SMI 16.1 / 16.1 / 16.1 per 2 s
  - CPU%c6 ≈ 56–57; CPU%c7 ≈ 28–30; SAMMHz 354 / 367 / 382
- **SoC (Pkg − Core − GFX) during video:** 3.85 / 3.85 / 3.87 W (idle: 3.52 W).
- **NVMe:** writes 225 / 208 / 145 KB/s; zero-write samples 54 / 58 / 61%.
- **Core-overhead re-fit (`full_cal`):** 37.3 mJ/sample, −0.3 mW, R² 0.990 → 18.4 mW at 0.5 Hz (all blocks). Re-fit in the verification pass (8 `freq_*` blocks, interpolated anchors): 36.2 mJ/sample, +1.3 mW, R² 0.995 → 19.4 mW. `quick_cal`: R² 0.11–0.21 (not reproducible).
- **IRQ 35 (verification pass):** present in 114 / 101 / 43 of 900 samples (12.7 / 11.2 / 4.8%); maximum 4,228 / 4,302 / 4,234 per second.
- **`current_a` changes between consecutive samples:** 72.6 / 74.5 / 72.0%.
- **Coulomb (start − end) vs V×I:** 12.31 vs 12.25 W (+0.5%), 14.10 vs 13.31 W (+6.0%), 15.82 vs 14.70 W (+7.6%).
- **Fan RPM per 10% slice:** 30% run 1129–1733; 65% 1329–1853; 100% 1586–1850.
- **psys:** 0.3750–0.3808 W across all samples.
- **Wall per-block spread (`full_cal`):** 8.546–9.438 W; same-condition round-to-round differences up to 0.73 W.

### 10.4 Kernel source excerpts relied on

Paths at upstream tag `v7.3.10`, which is byte-identical to Fedora kernel-ark tag `kernel-7.3.10-0` for every file listed in §0.3. The first draft cited `master`; every item below was re-checked at v7.3.10.

- `drivers/nvme/host/core.c`: `nvme_configure_apst()`, `nvme_apst_get_transition_time()`, `nvme_set_latency_tolerance()`, module parameters (0644), `dev_pm_qos_expose_latency_tolerance()` when APST is enabled.
- `drivers/nvme/host/pci.c`: Kingston quirks (`2646:2262` / `2646:2263` → `NVME_QUIRK_NO_DEEPEST_PS`; no `2646:5028` entry); `acpi_storage_d3()` → `NVME_QUIRK_SIMPLE_SUSPEND`.
- `drivers/net/ethernet/stmicro/stmmac/dwmac-motorcomm.c`: `pci_disable_link_state(pdev, PCIE_LINK_STATE_L1)` in probe; `.pm = &stmmac_simple_pm_ops`; no `pm_runtime_*` calls.
- `drivers/net/ethernet/stmicro/stmmac/stmmac_main.c`: `pm_runtime_resume_and_get()` in open; `DEFINE_SIMPLE_DEV_PM_OPS(stmmac_simple_pm_ops, stmmac_suspend, stmmac_resume)`.
- `drivers/pci/pcie/aspm.c`: `__pci_disable_link_state()`, `aspm_attr_store_common()`, `policy_to_aspm_state()` (`POLICY_DEFAULT` → `link->aspm_default`), `link->aspm_default = link->aspm_enabled` at init.
- `drivers/mmc/host/sdhci-pci-gli.c`: `sdhci_gl9767` (no `allow_runtime_pm`), `gl9767_set_low_power_negotiation()`; `sdhci-pci-core.c` runtime-PM allow path.
- `drivers/platform/x86/intel/pmc/arl.c`: `arl_h_pmc_list`, `arl_h_d3_fixup()` (NPU 0x7d1d, GNA 0x774c); `mtl.c`: `mtl_socm_ltr_show_map` (28 entries), `mtl_ioep_ltr_show_map`; `core.c`: `ltr_ignore` / `ltr_restore` debugfs, `warn_on_s0ix_failures`, `ltr_ignore_all_suspend` handling in suspend and resume.
- `tools/power/x86/turbostat/turbostat.c`: `compute_average()` divides `tsc` / `aperf` by CPU count, `smi_count` is summed.
- **Added in the verification pass:**
  - `drivers/pci/pci-driver.c`: `local_pci_probe()` (probe-time `pm_runtime_get_sync()` and its comment), `pci_pm_suspend_noirq()` (unbound device → `goto set_unknown`, no D3; `skip_bus_pm` keeps a parent bridge in D0 when a child stays in D0), `pci_pm_runtime_suspend()` (unbound devices left in D0).
  - `drivers/pci/pci.c`: `pci_bridge_d3_possible()` (x86 native hot-plug ports → false unless the platform vouches, Thunderbolt or `pcie_port_pm=force`); `pci_dev_check_d3cold()`.
  - `drivers/pci/pcie/portdrv.c`: `pm_runtime_allow()` only when `pci_bridge_d3_possible()`; `pcie_port_runtime_suspend()` → `-EBUSY` without `bridge_d3`.
  - `drivers/pci/pcie/aspm.c`: `pci_calc_aspm_disable_mask()` (L1 ⇒ L1SS); `pcie_config_aspm_link()` (`state &= aspm_capable & ~aspm_disable`); `PCIE_LINK_STATE_L1SS` includes the PCI-PM substates.
  - `drivers/nvme/host/hwmon.c`: `nvme_hwmon_read()` → `nvme_hwmon_get_smart_log()` on every temperature read.
  - `drivers/nvme/host/pci.c`: `noacpi` parameter (0444) gating `acpi_storage_d3()`; the Kingston NV1 / A2000 TUXEDO simple-suspend exclusion in `check_vendor_combination_bug()`.
  - `drivers/platform/x86/intel/pmc/core.c`: `pmc_core_ltr_ignore_all()` (re-enables index 6, ME), `pmc_core_send_ltr_ignore()` index arithmetic, `pmc_core_suspend()` / `pmc_core_resume_common()` messages, conditional `s0ix_blocker` / `pkgc_ltr_blocker_show` debugfs files.
  - `cnp.c`: `cnl_suspend()` ignores GBE (index 3).
  - `arl.c`: `arl_h_resume()` → `cnl_resume()`; no `pc_guid`.
  - `core.h`: `MTL_SOCM_NUM_IP_IGN_ALLOWED` 25, `ADL_NUM_IP_IGN_ALLOWED` 23.
  - `arch/x86/events/intel/cstate.c`: `INTEL_ARROWLAKE_H` → `adl_cstates` (PC2/3/6/8/10).
  - `drivers/idle/intel_idle.c`: no Arrow Lake-H entry.
  - `drivers/mmc/host/sdhci-pci-gli.c`: `sdhci_gl9767_set_clock()` (low-power negotiation re-enabled on every clock change; UHS-II wake-up wait present).

---

## 11. Evening update (2026-12-23, 22:40): sleep investigation

The full write-up is in `20261223_claude_readonly/SLEEP-INVESTIGATION.md`. Summary:
- **s2idle PC2 cap: root cause confirmed by test.** The YT6801 Ethernet stays in D0 during suspend (`stmmac_pci_plat_suspend` never requests D3), which keeps root port 00:1c.0 in D0 and power gate `SPB_PGD0` open. With the chip and 00:1c.0 in D3cold, a 20 s s2idle reached **PC10 for 18.68 s** (it was 0 before).
- **S0ix still fails.** The PMC requirements latched at PC10 entry show the NVMe port group `SPE_PGD0` (I/O die) not power-gated, plus `ITSS_CLK_SRC_REQ_STS` unmet. The NVMe stays in D0 because the BIOS's `RP11.PXSX._S0W` returns 0 while the driver uses "simple suspend".
- **Awake idle is a separate problem:** removing the Ethernet did not unlock awake PC3+.
- This supersedes the earlier sections where they disagree. The earlier summary of `pci_pm_suspend_noirq()` for unbound devices has no bearing on the result, which was measured.

## 12. Update 24 Dec 00:45 — sleep investigation finished

**S0ix reached for the first time** (18.6 s of 20.4 s, deepest substate S0i2.2) with three fixes applied temporarily: Ethernet chip removed, HPET counter stopped, patched SSDT16 (NVMe slot RTD3 unlocked). Full chain, evidence and remaining work: `20261223_claude_readonly/SLEEP-INVESTIGATION.md` §11–§15.
