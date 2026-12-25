> Moved from powershock on 25 Dec 2026. Path references inside: `scripts/` → `research/scripts/`; `tests/`, `acpi_tables/`, `acpi_test/` → `research/raw/` (kept locally, not published); `fixes/installed/` and `fixes/ssd-rtd3-ssdt16-v3/` → `payload/` and `acpi/` of this repo. Names `powershock-*`/`ps-*` in the text are the first install; this repo installs them as `deepidle-*`.

# Why the laptop doesn't sleep deeply — Claude's read-only investigation (2026-12-23, evening)

Machine: Slimbook Executive-14-UC2, Core Ultra 7 255H (Arrow Lake-H), Fedora 45 KDE, kernel 7.3.10-300.fc45.
Method: read-only (logs, sysfs, journal, ACPI tables, kernel v7.3.10 source). Every state-changing command was run by the user, not by Claude.
Files in this folder: `acpi_tables/` (raw ACPI dump), `eth_d3cold_test.txt` (test output), `eth_d3cold_test_kernel_log.txt` (kernel log of that test, incl. the full S0ix-failure status dump), `pmc_full_awake.txt` (full PMC debugfs dump, taken after the test).

---

## 1. Bottom line

| Layer | Status | Blocker |
|---|---|---|
| Package C-states in s2idle (PC2 → PC10) | **Root cause confirmed by test** | Motorcomm YT6801 Ethernet (2c:00.0) stays in D0 during suspend → its root port 00:1c.0 stays in D0 → power gate `SPB_PGD0` never closes → package capped at PC2 |
| Platform S0ix (SLP_S0) in s2idle | **Still failing; next blocker identified, cause not yet proven** | NVMe port group `SPE_PGD0` (PMC1, the CPU's I/O die) does not power-gate → I/O die never meets its S0i2.0 conditions |
| Awake idle (PC3+ never seen) | **Separate problem, not caused by Ethernet** | Unknown; leading hypothesis: NVMe's constant 4 µs latency request (LTR) |

Test result (user ran `eth_d3cold_test.sh` at 22:31–22:33, on battery, cable unplugged, 20 s `rtcwake -m freeze`):

| Package state during the 20 s sleep | Before (Check #8 / #16, Ethernet on) | Ethernet chip + 00:1c.0 in D3cold |
|---|---|---|
| PC2 | whole sleep | +0.39 s |
| PC6 | 0 | +0.0004 s |
| PC8 | 0 | +1.67 s |
| **PC10** | **0** | **+18.68 s (~90 %)** |
| SLP_S0 / S0ix | 0 | 0 (`CPU did not enter SLP_S0!!! (S0ix cnt=0)`) |

Units: `package_cstate_show` reports µs (kernel `drivers/platform/x86/intel/pmc/core.c:1226`: `pcstate_count *= 1000; do_div(pcstate_count, tsc_khz)`).
Raw: before C2 13006954137 / C8 0 / C10 0 → after C2 13007339949 / C6 413 / C8 1669823 / C10 18676093.

Caveat: a single 20 s run. The direction is unambiguous (0 → 18.7 s of PC10), but battery-drain numbers for a long sleep were not measured.

---

## 2. Why the Ethernet chip stays on during suspend (source-verified)

1. **Kernel log, Check #16 (22:02) and this test:** `dwmac-motorcomm 0000:2c:00.0: PCI PM: Suspend power state: D0` + `Skipped`, and `pcieport 0000:00:1c.0: D0` + `Skipped`.
2. **Driver code, v7.3.10:** `dwmac-motorcomm` uses `stmmac_pci_plat_suspend()` (`drivers/net/ethernet/stmicro/stmmac/stmmac_libpci.c`), which does `pci_save_state()` + `pci_disable_device()` + `pci_wake_from_d3()` but **never** `pci_set_power_state(D3hot)`.
3. **PCI core, `pci_pm_suspend_noirq()` (`drivers/pci/pci-driver.c`):** because the driver already saved state, the core skips `pci_prepare_to_sleep()`; the device stays D0; a D0 child sets `skip_bus_pm` on its parent, so root port 00:1c.0 also stays D0.
4. **ASPM:** the driver disables ASPM L1 at probe ("unconditionally for safety"). Saved lspci: 00:1c.0 / 2c:00.0 `ASPM Disabled`, L1SS all off. Check #9 re-enabled L1/L1.1/L1.2 via sysfs and still got PC2 only. A public report (§4) says ASPM L1/L1SS is broken on YT6801 rev 01. This machine has rev 01 (`lspci -n`: `1f0a:6801 (rev 01)`).

---

## 3. The BIOS supports powering this port off; Linux just never asks

Mapping (sysfs `firmware_node`, read-only):

| PCI | ACPI | Device |
|---|---|---|
| 00:1c.0 | `\_SB.PC00.RP05` | root port of the Ethernet chip |
| 2c:00.0 | `\_SB.PC00.RP05.PXSX` | Motorcomm YT6801 |
| 00:06.0 | `\_SB.PC00.RP11` | root port of the NVMe |
| 01:00.0 | `\_SB.PC00.RP11.PXSX` | Kingston SNV3S500G (fw SDU00103) |
| 00:1c.5 | `\_SB.PC00.RP06` | root port of the SD reader (hot-plug) |
| 2d:00.0 | `\_SB.PC00.RP06.PXSX` | Genesys GL9767 SD reader |

**DSDT, Slimbook's custom Ethernet block on RP05 (byte offsets ≈106540–107090), active when the NVS flag `YTLN == 1`:**
- `RP05._S0W` returns 4 (D3cold allowed); `RP05.PXSX._S0W` returns 4; `_PRW` = `GPRW(0x69, 0 or 4)` depending on `WOL5`.
- `PowerResource PXP_`: `_STA` returns 0 if `VDID == 0xFFFFFFFF`; `_ON`: `SPCO(SCLK=2, 1)` (enables PCIe source clock 2), `Sleep(100)`, `SGOV(0x0F040014, 1)` (GPIO, likely power/reset), `L23D`; `_OFF`: `DL23`, `SGOV(0x0F040014, 0)`, `SPCO(2, 0)`.
- `_PR0` / `_PR3` = `{PXP_}`; `_DSD` with `FundamentalDeviceResetTriggeredOnD3ToD0`.
- sysfs confirms `RP05` has `power_resources_D0/D3hot = LNXPOWER:01`, so `YTLN` is indeed 1 on this machine.

**This block explains the 4 boot errors** `ACPI BIOS Error (bug): Failure creating named object [\_SB.PC00.RP05._S0W / .PXP / ._PR0 / ._PR3], AE_ALREADY_EXISTS`: Intel's reference RTD3 table (`SSDT16`, OEM table id `ArlH_Rvp`) tries to create the same objects again after the DSDT already did. They're duplicate definitions, so the errors are harmless.

Other BIOS facts decoded from raw AML bytes (SSDT16):
- Root-port `_S0W` (RP01…RP12): `If (CondRefOf(RD3C)) { If (RD3C == 2) Return 4 } Return 0`.
- DSDT `Name(RD3C, …)` per root port: **2 for every port except RP06, which has 1** → `RP06._S0W` = 0 → the kernel refuses D3 for the SD reader's hot-plug root port 00:1c.5 (`acpi_pci_bridge_d3()` returns false when `_S0W` ≤ D2). The SD chip itself still reaches D3hot. **Not an S0ix blocker:** `SPB_D3_STS` isn't in the S0ix requirement table, and `SPB_PGD0` gated during the test.
- `RP11.PXSX._S0W` (the NVMe, SSDT16 offset 16851): the first statement is `Return (Zero)`; everything after it is dead code. So ACPI allows only D0 for the NVMe during s2idle (see §5).
- `RP01.PXSX._S0W` has the same `Return (Zero)` pattern; RP01 has no physical device here.

---

## 4. Independent confirmation: same model, public report (pages fetched and read)

- **omacom/omarchy-pkgs PR #4589** (draft, opened 2026-12-03): Slimbook Executive-14-UC2, Core Ultra 7 255H, YT6801 rev 01 at 2c:00.0 (`enp44s0`), kernel 7.3.6.
  - Stock: Package C6/C8/C10 = 0/0/0, `SPB_PGD0_PG_STS = No`, battery 9.48 W.
  - With a runtime-PM patch to `dwmac-motorcomm` that lets 2c:00.0 and 00:1c.0 reach D3cold: `SPB_PGD0 = Yes`, PC6/8/10 present, battery 6.51 W (awake idle).
- **omacom/omarchy-pkgs PR #5711** (open, 2026-12-14): same machine; "~5.0 W / 0 % Pkg C10" → "2.60 W min / 3.11 W avg", ~90 % PC10.
  - Says the root port stays active in D0/D3hot because "ASPM L1/L1SS broken on rev 01".
  - Plug-in wake within ≤ 5 s (polls the PHY).
- **basecamp/omarchy PR #21483:** udev rule `ATTR{power/control}="auto"` for 1f0a:6801. It only helps together with the kernel patch.
- **TUXEDO FAQ:** the mainline YT6801 driver "causes significantly increased power consumption during suspend on Intel-based devices". TUXEDO moved affected models back to its DKMS driver, which calls `pci_set_power_state(D3hot)` on suspend.
- None of these patches is upstream in Linux.

Difference on this machine: with Ethernet off, **awake idle did not improve** (PC3+ still 0, PkgWatt 4.61 → 4.46 W), unlike the Omarchy machine. That suggests a second awake-only blocker here (§6).

---

## 5. Next blocker: S0ix — what the PMC says

`lpm_latch_mode = [c10]` → the "Status" column of `substate_requirements` latches at **PC10 entry**. The only PC10 since boot was the test sleep, so that column shows what was met *while the package was in PC10*. 116 conditions are required for S0i2.0 (the shallowest S0ix level); 101 were met. **The 15 unmet:**

| PMC | Element | Interpretation |
|---|---|---|
| pmc1 | **SPE_PGD0_PG_STS** | **NVMe port group (00:06.0 / 01:00.0) not power-gated — most likely root cause on the I/O die** |
| pmc1 | SBR0–SBR4_PGD0, IOE_D2D_PGD1 | I/O-die sideband/die-to-die blocks not gated — likely a consequence |
| pmc1 | AON3_OFF, AON3_SPL_OFF, REF_PLL_OFF | always-on island / PLL still running — consequence |
| pmc0 | IOE_COND_MET_S02I2_0_REQ_STS | SoC die waiting for the I/O die (pmc1) — consequence of the pmc1 rows |
| pmc0 | AON3_OFF, FABRIC_PLL_OFF | consequence |
| pmc0 | **ITSS_CLK_SRC_REQ_STS** | interrupt/timer subsystem still requests its clock — **open question**, not explained yet |
| pmc0 | ARC_IDLE_REQ_STS | not met at PC10 entry, met now (live) — open question, low priority |

**NVMe facts:**
- Boot log: `nvme 0000:01:00.0: platform quirk: setting simple suspend`, from the BIOS `StorageD3Enable` property. So on suspend the driver fully shuts the controller down and expects the PCI core to put it in D3.
- But `RP11.PXSX._S0W` returns 0, so `acpi_dev_pm_get_state()` gives a maximum of D0. The drive stays in D0 (shut down), and 00:06.0 stays in D0 via `skip_bus_pm`. Both are in the kernel log.
- ASPM L1, L1.1 and L1.2 are enabled on the NVMe link (sysfs `link/*` all 1).
- The NVMe sends a constant LTR requirement of **4096 ns** (PMC1 `SOUTHPORT_E` RAW `0x84808480`, requirement bit set).
- **Hypothesis (not verified):** a link enters L1.2 only if the reported LTR ≥ `LTR_L1.2_THRESHOLD`. A 4 µs LTR is probably below the threshold, so the link would stop at L1.1 and the port group can't power-gate. Next read-only step: read the threshold and the drive's power-state/APST tables (`nvmeinfo.sh`).

**Correction to Claude's own earlier chat statement:** at 22:34 Claude said "the NVMe's power gate (SPE) closed fine during the sleep". That was **wrong**. The kernel's failure dump doesn't list SPE at all (its PMC1 map only has SPA–SPD), and Claude misread "absent" as "met". The requirements table shows SPE was **not** gated.

---

## 6. Awake idle (separate issue)

- turbostat 20 s, awake, battery: PC2 43.0 % → 43.5 %, PC3–PC10 0 → 0, PkgWatt 4.61 → 4.46 W, Any%C0 ≈ 48 %, IRQ ≈ 1,900/s. This is before vs after powering the Ethernet off.
- So removing Ethernet alone does not unlock awake PC states here.
- In s2idle the PMC ignores LTRs (`pmc_core_ltr_ignore_all`), but awake it doesn't. The NVMe's 4 µs request (and the aggregated `IOE_PMC` 6144 ns) is the leading awake suspect. Check #11 tested ignoring index 41 awake **while Ethernet was still on**, so that test doesn't rule this out. Not tested yet.

LTR table (awake, after the test), decoded from RAW values:

| Index | Source | RAW | Requirement? | Value |
|---|---|---|---|---|
| 1 | PMC0 SOUTHPORT_B | 0x88418841 | yes | 66,560 ns |
| 4 | PMC0 XHCI | 0xbd0 | no | — |
| 6 | PMC0 ME | 0x08ff08ff | **no** (requirement bits clear) | — |
| 25 | PMC0 IOE_PMC | 0x84c084c0 | yes | 6,144 ns |
| 41 | PMC1 SOUTHPORT_E (NVMe) | 0x84808480 | yes | 4,096 ns |

→ The ME (index 6, the one LTR the kernel never ignores in suspend) is **not** sending a latency requirement. That closes the earlier open question about the ME.

---

## 7. Notes on the test run itself

- Step B (driver unbound, `power/control=auto`) put 00:1c.0 into **D3cold** (runtime suspended) and 2c:00.0 into D3cold, and PMC live status showed `SPB_PGD0_PG_STS = Yes`. That had never been seen before.
- The kernel source explains why this works without a patch (`pci-driver.c:1346`): "If pci_dev->driver is not set (unbound), we leave the device in D0, but it may go to D3cold when the bridge above it runtime suspends."
- **Undo partly failed:** re-binding the driver right after power-up read all-ones from the chip (`User ID: 0xff, Synopsys ID: 0xff`, `eFuse contains no valid MAC address`, `Cannot register the MDIO bus`, `probe … failed with error -5`).
  - So the chip was not ready yet. Nothing is damaged; a reboot restores it, or a retried bind after the port has been powered for a while.
  - For future runs: set 00:1c.0 `power/control=on`, wait a few seconds, then bind.
- `spd5118 … resume -6` (DDR5 temperature-sensor resume error) appears on every resume and is unrelated.

---

## 8. Other findings (not sleep blockers)

- **thermald:** in adaptive mode it switches every thermal zone to `user_space`, and on the failure path seen in the journal ("couldn't create any zones", then "Unsupported cpu model" exit) it doesn't restore them. That's why all zones are stuck at `user_space`, and fans FN03/FN04 stay latched on (ACPI fan state also survives s2idle). This affects fan noise/power, not PC10/S0ix.
- **Intel ME:** `fw_status` HFSTS1 `0xA0000255`, `mfg_mode` bit set, HFSTS6 = 0 → by coreboot's logic, manufacturing mode was never closed. This is a security note; no evidence it affects power.
- **GL9767 SD reader:** the May 2026 lkml patch (2605.2/13851) is not in 7.3.10. The original GL9767 suspend bug (bugzilla 219284) was fixed in 6.12 by `gl9767_set_low_power_negotiation()` in `set_clock`, which 7.3.10 has. The SD chip reaches D3hot in suspend. Not a blocker.
- **IRTL MSRs = 0 / NOTvalid:** seen on other Meteor/Arrow Lake machines; not a blocker.

---

## 9. Pending / next steps

1. **Read-only:** `sudo sh /tmp/claude-1001/s/008766454341/scratchpad/scripts/nvmeinfo.sh > ~/powershock/logs/20261223_claude_readonly/nvme_link_info.txt 2>&1`. This reads lspci -vvv for 00:06.0 + 01:00.0 (L1.2 threshold), NVMe identify (power states) and the APST / power-state features.
2. Then a reversible NVMe test for S0ix (to be designed from that data; candidates: one boot with `nvme.noacpi=1`, so the driver keeps the drive in its lowest power state instead of the shutdown path).
3. Investigate `ITSS_CLK_SRC_REQ_STS`.
4. Permanent Ethernet fix that keeps Ethernet working: the Omarchy runtime-PM patch (self-built module on Fedora) or TUXEDO's DKMS driver. Unbinding permanently would break Ethernet, which violates the "no network crippling" constraint.

---

## 10. Update 23:10 — read-only data gathered after the PMC dump

**NVMe link** (`nvme_link_info.txt`, `lspci -vvv` + `nvme id-ctrl` + `get-feature`, all read-only):
- `LTR1.2_Threshold = 116736 ns` on both ends (00:06.0 and 01:00.0). The kernel computes it as 2 + 4 + T_CommonMode (60 µs) + T_PwrOn (50 µs) µs.
- The SSD reports LTR **4096 ns** in **40/40** samples over 20 s (RAW `0x84808480`, requirement bit set).
- ASPM L1.2 is only entered when the reported LTR ≥ threshold → **the NVMe link can never enter ASPM L1.2** as configured.
- Drive power states (Kingston SNV3S500G, fw SDU00103):
  - PS0/1/2 operational: 5.0 / 4.0 / 3.0 W.
  - PS3 and PS4 non-operational, both 0.3 W. Entry/exit latency: PS3 10 ms / 50 ms, PS4 50 ms / 100 ms.
  - APST is enabled; its table moves the drive to PS3 after 2000 ms idle. PS4 is excluded because its total latency (150 ms) exceeds the kernel's 100 ms tolerance; PS4 also uses the same 0.3 W.
  - `rtd3r` = 100 ms, `rtd3e` = 500 ms.
- Corrected L1SS register values (Control 1): 00:06.0 @0x208 = `0x40723c1f`, 01:00.0 @0x214 = `0x4072000f`.

**HPET** (read via `/dev/mem`, read-only):
- `hpet: HPET dysfunctional in PC10. Force disabled.` is in the boot log, and `hpet_enable()` returns before touching any register.
- So the BIOS setting stays: `GEN_CONF = 0x1` (ENABLE_CNF = 1), main counter running at 19.2 MHz since boot (390.6 × 10⁹ ticks ≈ 5.6 h).
- 8 timers, none with interrupts enabled. Comparators: T0 `0xcded638`, T2 `0x532d8528`, the rest `0xffffffff`.
- Linux doesn't use it: clocksource `tsc` (available: `tsc acpi_pm`), clockevents `lapic-deadline`, no broadcast device, no IRQ 0.

**Research results (background agent, web sources):**
- `ITSS_CLK_SRC_REQ_STS` is bit 19 of the PMC0 "vnn_misc" requirement register (Linux `mtl.c` / `arl.c`). Intel has no public definition.
  - Community reverse-engineering on Alder Lake-P and Raptor Lake-U (github.com/labrouss/S0ixStandby PR #11, issue #13) found that the bit flips to "met" the moment the HPET's ENABLE_CNF is cleared. They also found a trap: a stopped HPET whose counter equals a comparator holds the bit unmet.
  - The same unmet pair (ITSS_CLK_SRC + ARC_IDLE) appears unresolved in other ARL-H/MTL reports (CachyOS issue 1026 on an ARL-H 285H, StarLabs firmware issue 465, a ThinkPad P1 Gen 7 write-up).
  - Linux ≥ 6.x stops PIT channel 0 when unused, so the 8254 is an unlikely cause.
- NVMe precedents:
  - Framework 12 with a Kingston NV3 (forum thread 85433): with StorageD3Enable the SSD reached D3hot but its link stayed in L1 (no L1.1/L1.2). The fix was an SSDT that powers the root port off (RD3C = 2 → D3cold), giving 99.8 % S0ix.
  - ThinkPad X1 Carbon Gen 11 with a WD SN730 (omarchy PR 21875): lowering the threshold to 0 did not help; root-port D3cold did.
  - So lowering the threshold might not be enough if the drive never releases CLKREQ#; test B/S2 will show this.
  - `nvme.noacpi=1` keeps the drive in D0 in its deepest NVMe power state, so ASPM L1.2 (and the LTR condition) still applies. On this drive it's expected not to help.

**Test plan approved by the user at ~23:00:** A (Ethernet off/on procedure), B (NVMe threshold awake), C (HPET stop awake), S1–S3 (20 s sleeps). All temporary, auto-reverted, scripts in `/tmp/claude-1001/s/008766454341/scratchpad/scripts/tests/`, reviewed by an independent Opus 5.5 (xhigh) agent before running. Results go to `tests/`.

---

## 11. Results of tests A, B, C, S1, S2, S3 (run 23:21–23:23, on battery, all changes reverted automatically)

Scripts: `/tmp/claude-1001/s/008766454341/scratchpad/scripts/tests/` (reviewed by an Opus 5.5 xhigh agent; its 1 critical + 7 major fixes were applied before running).
Full log: `tests/run_all.txt`. Per-sleep: `tests/S*_kernel.txt`, `tests/S*_pmc_after.txt`, `tests/S*_req_before.txt` and `tests/S*_req_after.txt`.

| Test | What changed (temporarily) | Result |
|---|---|---|
| A | Ethernet off → on, twice (remove 2c:00.0 → 00:1c.0 reaches D3cold → power port on, rescan bus 2c) | **PASS** both cycles: driver bound, same MAC `xx:xx:xx:xx:xx:xx`, BAR0 correct, no kernel complaints. This also repaired the broken state left by the first test. |
| B | NVMe LTR_L1.2_THRESHOLD 116736 → 1024 ns, awake, 10 s | `SPE_PGD0` live: 0/40 before, **0/40 with the lowered threshold**. Link clean (no AER/DevSta bits, reads OK). |
| C | HPET ENABLE_CNF 1 → 0, awake, 10 s | `ITSS_CLK_SRC_REQ_STS` live: **0/40 with HPET running → 40/40 with HPET stopped**. |
| S1 | Ethernet off | 20.2 s sleep: **PC10 +18.55 s (92 %)**, PC8 +1.67 s, PC2 +0.29 s. SLP_S0 0. |
| S2 | Ethernet off + NVMe threshold 1024 ns | 19.7 s: PC10 +18.01 s, PC8 +1.66 s. SLP_S0 0. **`SPE_PGD0` still unmet**, `ITSS_CLK_SRC_REQ` unmet. |
| S3 | Ethernet off + NVMe threshold + HPET stopped | 19.5 s: PC10 +17.79 s, PC8 +1.69 s. SLP_S0 0. **`ITSS_CLK_SRC_REQ` now met**. Still unmet: `SPE_PGD0` (pmc1), `IOE_COND_MET_S02I2_0`, `ARC_IDLE_REQ`, plus consequential PLL/AON/sideband rows. |

During all three sleeps: NVMe 01:00.0 and its port 00:06.0 stayed D0 (`PCI PM: Skipped`), the SD port 00:1c.5 stayed D0, everything else was D3hot/D3cold. SSD error registers stayed 0. Every setting was verified back to its pre-flight value at the end.

### Conclusions after these tests
1. **PC10 blocker = Ethernet.** Reproduced 3 more times (S1–S3, about 18 s of PC10 per 20 s sleep, versus 0 with Ethernet on).
2. **S0ix blocker #1 = the HPET counter the BIOS leaves running.** Proven in two ways:
   - The `ITSS_CLK_SRC_REQ` bit follows the HPET enable bit exactly (0/40 → 40/40 while awake).
   - The requirement is met during sleep once the HPET is stopped (S3).
   - Linux prints "HPET dysfunctional in PC10. Force disabled." but never clears ENABLE_CNF.
3. **S0ix blocker #2 = the NVMe port group (SPE) never powers down while the SSD stays in D0.** Lowering the L1.2 threshold does **not** fix it (S2, S3), so the LTR/threshold theory alone is insufficient. That matches the Framework/NV3 and X1 Carbon precedents, where only cutting power to the SSD's root port (D3cold) worked. The SSD stays in D0 because the BIOS's `RP11.PXSX._S0W` returns 0; its own dead code would have returned 4 (D3cold) for `RD3C == 2`, which RP11 has.
4. **Not yet proven:** whether the NVMe in D3 actually clears `SPE_PGD0`, and whether `ARC_IDLE_REQ` is a real blocker or a consequence. That needs one boot with a corrected `_S0W` (ACPI table override). It's a reboot test, so it needs the user's OK.

Leftover (per reviewer): the kernel's *saved* copy of the NVMe L1SS registers (used only for an error-recovery reset) may still hold the 1024 ns threshold. A normal reboot clears it.

---

## 12. Step 1 checks (23:31–23:54)

**#6 wake sources (read-only):** every real sleep this boot and the last ones ended normally (lid/power key or rtcwake). No spurious wakeups. suspend_stats fail=0.

**#1 deep sleep S3 (20 s, mem_sleep switched back to s2idle):** the laptop entered and left S3 fine, but on wake the platform asserted the **Wi-Fi hardware RF-kill** (`iwlwifi: Rfkill was toggled during suspend`, `wpa_supplicant: rfkill: WLAN hard blocked`, `wiphy_resume returns -132 (ERFKILL)`). Wi-Fi stayed down until the user powered off at 23:34. → **S3 is not a usable fix route** on BIOS N.1.17GOS11. (My earlier statement that Wi-Fi recovered by itself was wrong: I was looking at the next boot.) The reboot also cleared the saved NVMe L1SS leftover.

**#3 awake idle (`scripts/idle_test.sh`, log `tests/idle_awake.txt`, user hands-off, screen on, battery), 30 s per phase:**

| Phase | Pkg%pc2 | pc6 | pc8 | pc10 | PkgWatt |
|---|---|---|---|---|---|
| 1 normal | 59.7 | 0 | 0 | 0 | 4.05 |
| 2 Ethernet off | 58.7 | 0 | 0 | 0 | 3.93 |
| 3 + SSD LTR ignored (idx 41 PMC1:SOUTHPORT_E, 4096 ns) | 10.1 | 22.6 | 25.7 | 2.3 | **3.09** |
| 4 + HPET paused | 9.9 | 21.9 | 26.1 | 1.9 | 3.08 |
| 5 all restored | 60.4 | 0 | 0 | 0 | 4.03 |

→ **Awake, the cap at PC2 is the SSD's 4 µs latency request** (−0.95 W, −23 % package power). Ethernet off alone changes nothing awake. HPET has no effect awake (it matters only for S0ix). Phase 5 returning to the baseline shows the result is not drift. (A first run at 23:47 was invalid: the user was using the laptop.)
Not tested: SSD LTR ignored with Ethernet **on**. The remaining low PC10 share awake is probably the screen being on (not investigated).

**#5 fans (`scripts/fan_test.sh`, log `tests/fan_test.txt`):** thermald starts at boot, switches every thermal zone to `user_space`, then dies ("Adaptive policy couldn't create any zones", "THD engine init failed"), so Linux no longer steps the ACPI fan levels (FN03/FN04 = cooling_device7/8 stay "on"). But the **real fans (qc71_laptop hwmon) were at 0 rpm while those levels were "on"**, and they started by themselves at 47 °C (2126 rpm, pwm 76) and kept running after the policy was restored. So the physical fan is driven by the EC on its own. The thermald failure is cosmetic for power/cooling: **not a power leak**. (The step_wise run could not show the 45 °C level dropping, because the zone was at 45–47 °C during the test.)

**Step 1 complete.**

---

## 13. Step 2: one boot with the patched SSD table (24 Dec, 00:10)

Patch: SSDT16 `\_SB.PC00.RP11.PXSX._S0W`, `Return (Zero)` (A4 00 at offset 16856) changed to `Noop Noop` (A3 A3), so the BIOS's own code underneath runs (RD3C==2 → 4, ==0 → 0, else → 3). OEM revision 0x1000 → 0x1001, checksum fixed. Loaded via initrd table upgrade (`acpi_test/acpitest-ssdt16.cpio`, boot entry `…-acpitest.conf`, next-boot-only). Kernel confirmed: "ACPI: Table Upgrade: override [SSDT-ALASKA-ArlH_Rvp]", live table shows A3 A3. No new ACPI errors (only the 4 known RP05 duplicates).

Sleep test (`scripts/s2_test.sh sleep`, log `tests/S2boot_sleep.txt`): Ethernet off + HPET paused, 20 s s2idle:
- **NVMe 01:00.0: `Suspend power state: D3hot`** (it was always D0 before). The `_S0W` patch works on the SSD.
- **Root port 00:06.0 (RP11): still `D0` / `Skipped`.**
- PC10 +18.1 s (91 %), **S0ix 0**. Unmet S0i2.0 list identical to S3 (SPE_PGD0 + consequential rows + IOE_COND_MET + ARC_IDLE).
- SSD error registers 0, direct read OK, everything restored, Wi-Fi reconnected 6 s after resume.

Read-only follow-up: **the SSD (RP11.PXSX) and its root port (RP11) share one ACPI power resource, `\_SB.PC00.RP11.PXP_`** (both D0 and D3hot lists). So the SSD can only actually lose power when the root port also goes to D3cold. Because 00:06.0 stayed D0, PXP_ stayed on and the SSD ended in D3hot.

Open question: why does 00:06.0 stay in D0? RP11's own `_S0W` (SSDT16@15975) returns 4 when its RD3C == 2. Not hotplug, BIOS 2026, wake enabled, PME from D3cold supported, d3cold_allowed=1. Either the kernel thinks the bridge cannot do D3 (`bridge_d3` false → not power-manageable → stays D0), or RD3C for RP11 is not 2 at runtime (then the root port `_S0W` gives 0 and PXSX gives 3: this fits the observations equally well). Next: one sleep with ACPI power debug messages to tell which.

### 13b. Debug sleep (00:17, `tests/S2boot_sleep_v1dbg*.txt`): why the SSD slot stays on

ACPI debug messages during the same test:
```
ACPI: \_SB_.PC00.RP11.PXSX: Power state change: D0 -> D3hot      <- kernel asked D3hot, not D3cold
ACPI: \_SB_.PC00.RP11.PXP_: Power resource still in use          <- shared switch stays on
ACPI: \_SB_.PC00.RP11: GPEC7 enabled for wakeup                  <- pci_prepare_to_sleep ran for 00:06.0 ...
(no power state change for RP11)                                 <- ... and its target was D0
```
Explanation, from the DSDT: for every root port, the BIOS runs `If (PRMV == 1) RD3C = STD3` and `If (^PXSX.PNVM() || ^PXSX.PAHC()) RD3C = STD3`. That means "if an NVMe/AHCI drive is in this slot, replace the default RD3C=2 with the BIOS setting STD3" (GNVS byte 0x20a, the *Storage D3* setup option). The two observations pin down STD3:
- RP11._S0W = `If (RD3C == 2) Return 4; Return 0` gave D0, so RD3C ≠ 2.
- The patched PXSX._S0W (2→4, 0→0, else→3) gave D3hot, so RD3C ≠ 0.
So **STD3 is neither 0 nor 2, most likely 1** (direct read of GNVS via /dev/mem was refused by STRICT_DEVMEM).
→ **Root cause of the SSD blocker: the BIOS Storage-D3 setting is not set to D3cold. On top of that, the BIOS has the `Return (Zero)` bug in PXSX._S0W.** The root port RP11 stays D0, its power resource PXP_ (shared with the SSD) stays on, the CPU PCIe controller (SPE) can't power-gate, and there's no S0ix.

Patch v2 prepared (`acpi_test/acpitest-ssdt16-v2.cpio`, OEM rev 0x1002), not loaded yet:
- RP11._S0W (SSDT16@15975, scope `\_SB_.PC00.RP11`): `If (RD3C == 2)` → `If (!(RD3C == 0))` (7 bytes, same length), so it returns 4.
- RP11.PXSX._S0W (@16849): the v1 Noop patch plus `If (^^RD3C == 2)` → `If (!(^^RD3C == 0))`, so it returns 4.
Expected: SSD D3cold + root port 00:06.0 D3cold → PXP_ off → SPE gate can close.

### 13c. Patch v2 boot (00:28) and sleep (00:30, `tests/S2boot_sleep_v2dbg*.txt`)

- **NVMe 01:00.0 → D3cold, root port 00:06.0 → D3cold, `RP11.PXP_: Power resource turned off`**. The SSD resumed fine: `runtime resuming because [LNXPOWER:03] turned on`, direct read OK, AER 0. Wi-Fi up.
- PC10 +18.7 s, **S0ix still 0, SPE_PGD0 still unmet** (same list).

Why (SSDT16, RP11 scope): `PXP_._OFF` = `If (VDID != Ones) { If (GPRS(0) != 0) { DL23(); POFF() } }`, and
`GPRS(Arg0)`: `If (PGRT == 0) Return 0; If (RD3C != 2) { If (Arg0 != 2) { CEMP(1); Return 0 } }; If (PRMV == 1) Return 0; Return 1`.
With RD3C = STD3 ≠ 2, **GPRS(0) returns 0, so `_OFF` does nothing**: no L2/L3 entry, no PERST#, no `\_SB.PSD3(SLOT)`, no source-clock off, no power-GPIO off. `CEMP(1)` even keeps the clock enabled. The kernel's "turned off" only means `_OFF` was evaluated. `\_SB.PSD3` (DSDT@50206) writes the per-port D3 bits RPA0…RPE3 / APA0…APE3 of the PCIe controllers SPA…SPE. **This is what lets the SPE controller power-gate, and it is never called while STD3 ≠ 2.**

→ Root cause of the SSD blocker, complete: the BIOS *Storage D3* setting (STD3) ≠ 2 disables real RTD3 for the NVMe slot in three places: RP11._S0W, the (buggy) PXSX._S0W, and GPRS inside the power resource.

Patch v3 prepared (`acpi_test/acpitest-ssdt16-v3.cpio`, OEM rev 0x1003) = v2 + GPRS (RP11 scope, @16261): `If (RD3C != 2)` → `If (RD3C == 0x0000)` (8 bytes, same length), so GPRS returns 1 and `_OFF`/`_ON` really run POFF/PON.

### 13d. Patch v3 boot (00:36) and sleep (00:37, `tests/S2boot_sleep_v3dbg*.txt`): **S0ix REACHED**

Conditions: Ethernet removed + HPET paused + SSDT16 v3 (RP11._S0W, RP11.PXSX._S0W, RP11.GPRS patched).
- **`slp_s0_residency_usec` 0 → 18,584,260 µs (18.6 s of a 20.4 s sleep = 91 %)**, `last_hw_sleep` = 18.58 s.
- Substate residency: pmc0 S0i2.2 = 18,581,393 µs, pmc1 S0i2.2 = 18,581,728 µs. **The deepest substate (S0i2.2)**, not just S0i2.0.
- No "CPU did not enter SLP_S0" message for the first time.
- NVMe D3cold, root port 00:06.0 D3cold, PXP_ really off this time; the SSD resumed normally (`16/0/0 default/read/poll queues`, direct read OK, AER/DevSta 0). Wi-Fi up. Only the known benign `spd5118 … error -6`.
- The "not met at last PC10 entry" list printed afterwards is from a PC10 entry *after* wake (status latches at every PC10 entry), so it is not meaningful here: residency proves S0ix happened.

## 14. Conclusion: the full chain, proven

| Situation | Blocker | Proof |
|---|---|---|
| s2idle, PC10 | Ethernet YT6801 stays D0 (dwmac-motorcomm never requests D3), so root port 1c.0 stays on | Removal → PC10 92 %, 5 reproductions |
| s2idle, S0ix | HPET counter left running by BIOS (`ITSS_CLK_SRC_REQ`) | Awake 0/40 → 40/40; requirement met in sleep when stopped |
| s2idle, S0ix | BIOS *Storage D3* (STD3) ≠ 2 disables RTD3 of the NVMe slot RP11 in 3 places (RP11._S0W, GPRS in PXP_ power resource, plus the `Return (Zero)` bug in PXSX._S0W), so the SPE controller is never told the port is in D3 (`\_SB.PSD3`) | v1: SSD D3hot only; v2: D3cold on paper, `_OFF` no-op; v3: real power-off → **S0ix 91 %, S0i2.2** |
| awake idle | NVMe LTR 4 µs caps the package at PC2 | LTR ignore → PC6/8/10, −0.95 W, reversible |
| S3 deep | Not usable: Wi-Fi hard-rfkilled on resume | 23:31 test |

ARC_IDLE / IOE_COND_MET / AON / PLL rows were consequences: they cleared together with the three blockers.

## 15. Status at 00:45 (24 Dec) and what is left

| Situation | Causes | Fix | Missing |
|---|---|---|---|
| 1. Fully shut down | not investigated | — | overnight battery check (tonight) |
| 3. Sleeping (s2idle) | **proven** (§14) | proven in temporary form: S0ix 91 % | permanent versions (Ethernet script/driver, HPET stop at boot, SSDT16 v3 override or Slimbook BIOS fix) + real lid-close test + battery drain per hour (step 3) |
| 4. Awake idle, screen on | SSD LTR 4 µs proven as the main cap | LTR ignore (idx 41) shown, −0.95 W | does Ethernet also cap once the SSD is fixed? long-term side effects of ignoring the LTR? |
| 5. Awake, screen off | not tested | — | short test |
| 6. Working | not part of this | — | tomorrow morning |

Files: write-up = this file; scripts in `scripts/` (`idle_test.sh`, `fan_test.sh`, `s2_test.sh`); logs in `tests/`; table patches v1/v2/v3 in `acpi_test/`.
Still on the system: `/boot/acpitest-ssdt16.cpio` (= v3) and `/boot/loader/entries/<machine-id>-acpitest.conf`. Not the default and not set for the next boot: normal boot is unaffected. Delete or keep: user's decision.
Report for Slimbook: BIOS N.1.17GOS11 sets Storage D3 (STD3) ≠ 2 for the NVMe slot, and RP11.PXSX._S0W has an unconditional `Return (Zero)`. Together they prevent RTD3 of the SSD and S0ix on Linux.

### 16b. Run 2, complete (00:52–00:56, `tests/awake_on_off_run2.txt`)

| Round | pc2 | pc6 | pc8 | pc10 | PkgWatt | Whole laptop |
|---|---|---|---|---|---|---|
| 1 screen on, normal | 58.5 | 0 | 0 | 0 | 4.02 | 9.8 W |
| 2 screen on, SSD LTR ignored | 57.4 | 0 | 0 | 0 | 3.32 | 9.1 W |
| 3 screen on, SSD ignored + Ethernet off | 9.8 | 22.3 | 27.5 | 3.5 | 2.93 | **7.3 W** |
| 4 screen off, SSD ignored + Ethernet off | 5.6 | 3.5 | 8.7 | **56.2** | 2.39 | **3.2 W** |
| 5 screen off, SSD ignored | 75.9 | 0 | 0 | 0 | 2.83 | 4.4 W |
| 6 screen off, normal | 74.5 | 0 | 0 | 0 | 3.43 | 4.8 W |
| 7 screen on, normal (repeat) | 63.6 | 0 | 0 | 0 | 3.93 | 9.1 W |

Conclusions (this run + §12 idle test, where Ethernet off alone changed nothing):
- **Situations 4 and 5 (awake idle, screen on/off): both the SSD LTR and the Ethernet block deep package C-states.** Each alone: PC2 only. Ignoring the SSD LTR alone still saves ~0.6–0.7 W of package power, probably through the platform's other LTR-driven low-power decisions; Ethernet off alone ≈ 0.1 W.
- **Screen on: 9.8 → 7.3 W (−2.5 W, −25 %). Screen off: 4.8 → 3.2 W (−1.6 W, −33 %), PC10 56 %.**
- Round 7 ≈ round 1, so no drift worth mentioning.
- Display power features work: PSR2 enabled and IDLE, DMC DC5→DC6 count 2367. The low PC10 share with the screen *on* is most likely a measurement artifact: the terminal running the test (the Claude Code UI) redraws the screen continuously, which keeps waking the display pipe. To be confirmed with the terminal minimised or not animating.

### 16c. Run 3, terminal minimised (01:00–01:04, `tests/awake_on_off_run3_minimized.txt`)

| Round | pc2 | pc6 | pc8 | pc10 | PkgWatt | Whole laptop |
|---|---|---|---|---|---|---|
| 1 screen on, normal | 84.4 | 0 | 0 | 0 | 4.22 | 10.6 W |
| 2 screen on, SSD LTR ignored | 82.3 | 0 | 0 | 0 | 3.38 | 9.3 W |
| 3 screen on, SSD ignored + Ethernet off | 4.4 | 2.1 | 7.2 | **64.6** | **2.33** | **6.1 W** |
| 4 screen off, SSD ignored + Ethernet off | 4.4 | 2.2 | 2.9 | **66.2** | 2.27 | **2.8 W** |
| 5 screen off, SSD ignored | 78.1 | 0 | 0 | 0 | 2.74 | 4.3 W |
| 6 screen off, normal | 76.7 | 0 | 0 | 0 | 3.36 | 4.6 W |
| 7 screen on, normal (repeat) | 73.4 | 0 | 0 | 0 | 3.60 | 7.7 W |

- **Confirmed: the low PC10 with the screen on in run 2 was the animated terminal.** With a static screen and both fixes, PC10 is 65 % with the screen on (PSR2 working) and 66 % with it off.
- Baseline drift: round 1 (10.6 W, CorWatt 0.75, Busy 0.38 %) vs round 7 (7.7 W). Something ran during round 1, or the battery reading lagged the minimise. Conservative comparison uses round 7.
- **Screen on: normal 7.7 W (pkg 3.6 W) → both fixes 6.1 W (pkg 2.33 W): at least −1.6 W whole laptop, −1.3 W package. Screen off: 4.6 → 2.8 W (−1.8 W, −39 %).**
- Each fix alone still leaves the package at PC2. Both are needed.
- With both fixes, awake idle behaves as expected for a modern Intel laptop (PC10 majority, PSR2, DC6).

## 17. Other components ("draw extra power without blocking sleep") — 24 Dec 01:05–01:17

### 17a. Read-only device audit
| Item | State | Verdict |
|---|---|---|
| USB (webcam 2b7e:c906, Bluetooth 8087:0033, 2 internal hubs, both xHCI) | all `auto` + suspended | OK |
| Thunderbolt/USB4 NHI 00:0d.2, TBT root port 00:07.0 | runtime-suspended ~97 % of the time / D3cold | OK |
| Audio (snd_hda_intel, 2 codecs) | power_save=10, controller suspended | OK |
| Wi-Fi iwlwifi | power_save on (runtime PM `on` is normal while connected) | OK |
| Bluetooth | soft-blocked | OK |
| GPU i915 | RC6 enabled, residency ≈ 100 % of uptime; PSR2 enabled/IDLE; DMC DC5→DC6 | OK |
| NPU 00:0b.0, ME, SMBus, LPSS | suspended / D3hot | OK |
| NVMe APST | enabled (PS3 after 2 s) | OK |
| Ethernet Wake-on-LAN | `d` (disabled) | OK: no WoL drain in sleep/off |
| CPU | intel_pstate active, powersave, EPP balance_power, **no_turbo=0** (turbo on), tuned balanced-battery, intel_lpmd active | OK, no performance limits |
| Fans | EC-driven (§12) | OK |
| Keyboard backlight | not exposed to Linux | user: switch off with Fn if lit |
| **SD reader GL9767 (2d:00.0) + root port 00:1c.5** | runtime PM `on` (never suspends), ASPM L1.2 enabled, LTR 66.5 µs, no card | see 17b |
| Background CPU | only konsole/claude/kwin (the session itself); no hogs | OK |

### 17b. Measured (`scripts/extras_test.sh`, log `tests/extras_test.txt`), terminal minimised, SSD LTR ignored + Ethernet off throughout
| Round | pc10 | PkgWatt | Whole laptop |
|---|---|---|---|
| 1 screen on | 63.5 | 2.33 | 5.8 W |
| 2 screen on + SD reader runtime PM `auto` | 69.1 | 2.34 | 5.5 W |
| 3 screen off + SD `auto` | 62.5 | 2.28 | 2.5 W |
| 4 screen off | 67.1 | 2.27 | 2.3 W |
| 5 screen on (repeat) | 58.1 | 2.32 | 5.4 W |

- **SD reader: allowing runtime PM changes nothing.** The GL9767 stays D0/active even with `auto` (the sdhci-pci driver keeps it active), and the differences are within noise (±0.3 W battery, ±0.05 W package). Its 66.5 µs LTR does not stop PC10. Cost too small to measure, and it doesn't block S0ix (§13d). Not worth pursuing.
- **Wake-ups at true idle (per second):** timer ticks ~390–417 (16 CPUs, ~25/CPU: normal for KDE), Wi-Fi ~7, NVMe I/O ~1–4 (normal background writes: journald/btrfs), GPU 0–3, thermal 0.6, kernel IPIs ~20. **Touchpad (irq 35/146): 0.** The 55/s seen earlier was the user touching it.
- **Conclusion: no further component misbehaves while awake.** With both main fixes: ~5.4–5.8 W screen on (70 % brightness), ~2.3–2.5 W screen off, PC10 58–69 %.
- Still to check: long real sleep (periodic wake-ups over hours, drain %/h) and shut-down drain (tonight).

## 18. End of session (24 Dec 01:20)
Overnight shut-down test baseline: **01:20:05 CET, 52 %, charge_now 3,328,000 µAh, 15.439 V, on battery**. Handoff and plan: `TOMORROW.md`.

## 19. Overnight shut-down drain (situation 1)
- Shut down: 24 Dec 01:21:01 (end of boot -1). Powered on: 10:32:57, unplugged the whole time (normal boot, no table override). Read at 10:33:51.
- Battery: **52 % → 52 %**, charge_now 3,328,000 → 3,328,000 µAh, voltage 15.439 → 15.434 V.
- The gauge reports charge in **1 % steps** (3,328,000 = exactly 52 % × 6,400,000 µAh; even the ~1 min of boot didn't move it), so the result is: **< 1 % (< ~1 Wh) in 9 h 12 min, i.e. < ~0.1 W average when off.** Situation 1: OK, no off-state leak.
- Consequence for sleep measurements: with 1 % resolution, sleep drain must be measured over several hours (or several % of change), not minutes.

## 20. SD card reader cost test (24 Dec 10:45, normal boot, `scripts/sd_test.sh`, log `tests/sd_test.txt`)
SSD LTR ignored + Ethernet off throughout. Plan: remove the GL9767 (2d:00.0) like the Ethernet and let its port 00:1c.5 (\_SB.PC00.RP06) power down.

| Round | pc10 | PkgWatt | Whole laptop |
|---|---|---|---|
| 1 screen on, reader present | 59.4 | 2.34 | 5.7 W |
| 2 screen on, reader removed | **0** (pc2 77) | 3.05 | 8.1 W |
| 3 screen off, removed | **0** | 2.69 | 4.1 W |
| 4 screen off, reader rescanned back | **0** | 2.70 | 3.8 W |
| 5 screen on, back | **0** | 2.88 | 6.9 W |

What happened (observed):
- Removing the reader in software did **not** power it or its slot down: port 1c.5 stayed D0/active with runtime PM `auto` (it has ACPI power resources and d3cold_allowed=1, but Linux never suspended it; not investigated further).
- Removal **switched off ASPM on that link**. After the rescan: port 1c.5 LnkCtl "ASPM Disabled", L1SubCtl1 all `-` on both ends, sysfs `link/*` all 0. Before the test, L1 + L1.1 + L1.2 were all enabled (set by the BIOS at boot). Writing 1 to `link/l1_aspm`, `l1_*` had no effect (ASPM policy "default" keeps what it found at rescan, i.e. off).
- So this test could not measure "reader off". Instead it proved by accident: **with the SD link's power saving (L1.2) lost, PC10 goes 59 % → 0 % and the laptop draws about +1.5 W (screen off) to +2.4 W (screen on).**

Conclusions:
- The SD reader is cheap only because the BIOS enables L1.2 on its link at boot. In that state its cost is too small to measure (§17b), and it does not block S0ix (§13d). No fix needed. Rule: never remove/rescan it, and don't use tools that reset its ASPM.
- Linux cannot switch the reader off from software (the slot stays powered). Only a BIOS option (if any) could.
- **Until the next reboot the SD link has no power saving** (harmless, just costs power; the reader still works). A reboot restores the BIOS setting. Reboot needed before the working-scenario test.

## 21. Unused parts power down during normal use? (24 Dec ~11:07, 34 min uptime, user actively chatting)
Runtime-PM counters since boot (`runtime_suspended_time / total`), read-only:
- Off 97–100 % of the time: USB controllers 0d.0/14.0, all USB devices (webcam, BT, hubs), Thunderbolt NHI 0d.2 (99 %), NPU 0b.0, audio controller 1f.3 + both codecs (98 %), ME 16.0, LPSS I2C 15.x, SMBus. GPU render engine RC6 99.8 % of uptime.
- NVMe: no runtime PM (driver design); APST put it in PS3 (non-operational idle) in every sample.
- Wi-Fi 14.3: in use, own power save on.
- Never off: Ethernet 2c:00.0 (known problem) and SD reader 2d:00.0 (cheap with BIOS L1.2, §20). Chipset functions 00.0, 04.0, 08.0, 0a.0, 14.2, 1f.0, 1f.5 have no runtime PM; they are hardware-managed parts of the SoC (normal).
- Verdict: yes, unused components power down during use. Re-check these counters during the working test and with peripherals plugged in.

## 22. Live sanity check while using the laptop (24 Dec 11:10–11:14, normal boot, SD link ASPM still lost from §20; `scripts/live_check.sh`, log `tests/live_check.txt`, read-only)
User events: Ethernet cable in ~29 s, video ~38 s, cable out ~76 s, Seagate Expansion SW 1 TB USB 3 HDD (0bc2:2039, uas) in ~104 s, HDD ejected in KDE then unplugged ~203 s (user correction: it was ejected; "Synchronize Cache failed" is from the drive already being powered off by the eject). The user browsed files on it while connected.
- Ethernet: link up/down detected correctly, **100 Mb/s only** (gigabit NIC: cable or other end is 100 Mb). Device active the whole time, cable or not (known). Cable cost not separable (video started 10 s later; within ±0.5 W noise).
- Audio: suspended before the video, woke instantly with the video ✓ (stayed active to the end because the video kept playing; not tested whether it re-suspends after stopping).
- Video: package 4.2 → 5.6 W, GFX 0.05 → 0.36 W, Busy 1.8 → 5 %, GPU RC6 96 → ~78 %, battery ~10.4 → ~13.9 W (screen on, stock state, no PC10).
- USB HDD: xHCI 14.0 woke for it and re-suspended after unplug ✓. The drive stayed `active` for the ~100 s it was connected, battery +~4 W: expected, the user was browsing it. Not yet known whether it autosuspends after a longer idle (USB/SCSI runtime-PM settings could not be read: unplugged before the end). Check in peripheral round 2c with a few minutes idle.

## 23. Idle USB hard drive, 6.5 min (24 Dec 11:18–11:25, `scripts/hdd_check.sh`, log `tests/hdd_check.txt`, read-only)
User stopped the video, plugged the Seagate Expansion SW (NTFS "AstroVol", uas, USB 3 on xHCI 14.0) at ~14 s, then hands off.
- Audio: suspended ~25 s after the video stopped ✓ (open question from §22 answered).
- KDE auto-mounted the drive (`/run/media/user/AstroVol`, ntfs-3g/fuseblk) at ~35 s. Then 0 I/O, except a burst at ~232–257 s (~220 ops; not the user, likely KDE indexing/thumbnailing).
- **The drive never powered down in 6 min idle.** USB device 4-1 `power/control=on` (autosuspend not allowed; usbcore default delay 2 s is unused); SCSI disk sda `power/control=on`, autosuspend_delay=-1 (never). xHCI 14.0 active the whole time.
- Battery 14.4–15.9 W with the drive idle vs 10.4 W idle without it (same boot, §22 t=3–27 s): **~+4–5 W while it sits there idle** (bus-powered spinning disk + bridge + USB link). The drive's own firmware did not spin it down within 6 min either (no drop in watts).
- Why `on`: Linux only allows autosuspend by default for hubs; for other USB devices userspace (udev hwdb / tuned / TLP) must set `auto`. The webcam and BT are set to `auto`, this drive is not.
- Possible fixes (not tested yet): (1) eject when not in use (eject powers the drive off); (2) USB+SCSI runtime autosuspend (`power/control=auto` on 4-1 and sda + an sda autosuspend delay), some uas bridges misbehave with this; (3) the drive's own standby timer (udisks "standby timeout" / hdparm -S), often ignored by USB bridges.

## 24. Charger + peripherals (24 Dec 11:34–11:53, v3 test boot, `scripts/periph_test.sh`, log `tests/periph_test.txt`)
Awake = SSD LTR ignored + Ethernet removed (unless noted), 40 s screen off. Sleep = Ethernet removed + HPET paused + s2idle.

| Step | Awake pc10 | PkgWatt | Laptop W | Notes |
|---|---|---|---|---|
| R1 charger only | 58.5 | 2.84 | n/a (charging) | on AC tuned→balanced, EPP balance_performance (power-profile switch, normal) |
| R2a-1 Ethernet ON, no cable | 0 (pc2 72) | 3.06 | 4.8 | Ethernet blocks (known) |
| R2a-2 Ethernet ON, cable, 100 Mb | 0 (pc2 71) | 2.80 | 4.0 | the cable adds nothing; traffic moves off Wi-Fi |
| R2b USB stick 13fe:4200 | 58.5 | 2.71 | 2.8 | ctl=on, never suspends; ~+0.3–0.5 W, does not block |
| R2c + Seagate HDD | 56.7 | 3.10 | 7.2 | ctl=on; **+4.4 W**, does not block |
| R2d + Logitech receiver 046d:c52b | **0** (pc2 35, pc6 37) | 3.83 | 7.6 | ctl=on, wake=enabled; **blocks deep rest** (xHCI keeps polling the always-on HID receiver) |

Sleeps (20 s unless noted):
- R1 charger only: S0ix 85 %, but **S0i2.1** on both PMCs (not S0i2.2). Woke by RTC ✓.
- R2 all (stick + HDD + receiver + Ethernet cable), battery: S0ix 85 %, **S0i2.2** on both PMCs ✓. All USB devices present after resume ✓. → peripherals do not block sleep; the charger limits it to S0i2.1 (irrelevant: on wall power).
- R2 mouse wake check (60 s asked): the user moved the mouse, the laptop woke at 7.9 s, source = USB 3-5.2 Logitech receiver (wakeup counter) via xHCI GPE ✓. The mouse wakes the laptop by design; no spontaneous wake was seen in the 20 s sleep.
- Possible later fix for the mouse (user interested, uses a mouse often): receiver `power/control=auto` (autosuspend when still, remote wakeup on movement). Must be checked for first-movement lag (hard rule: no added UI latency).
- R2e wired headphones only (jack detected `on`), nothing playing: pc10 57.7 %, PkgWatt 2.37, laptop 2.5 W; audio controller + both codecs stayed suspended ✓. Headphones cost nothing and block nothing.
- R3 charger + all (stick, HDD, receiver, headphones, cable), awake: pc10 0 (receiver blocks, as R2d), PkgWatt 3.88; audio suspended ✓. Nothing new.
- R3 sleep, charger + all: S0ix 85 %, **S0i2.1** again (charger → S0i2.1 confirmed twice, battery → S0i2.2). All devices back after resume ✓.
- Oddity: the Logitech receiver came up with `power/wakeup=enabled` the first time (11:45) and `disabled` after being re-plugged (11:57). Not investigated; it only decides whether moving the mouse wakes the laptop from sleep.

### 24b. Summary of the peripherals test
- Sleep works with any combination of these devices plugged in (deepest level S0i2.2 on battery, S0i2.1 on the charger).
- Awake deep rest (PC10): blocked only by the **Logitech receiver** (and by Ethernet without the workaround). Stick, HDD, headphones, charger, Ethernet cable (with the workaround) do not block.
- Power hogs while plugged in: HDD +4.4 W, stick +0.3–0.5 W (both runtime PM `on`). Logged, no action (user decision for the HDD).

## 25. Working + full-power test (24 Dec 12:07–12:26, v3 boot, battery 41 %, video full-screen, `scripts/work_test.sh`, log `tests/work_test.txt`)
Heavy = `openssl speed sha256 -bytes 16384`, 90 s on all 16 cores, then 30 s on 1 core. Rounds 1–3 with the awake fixes on, round 4 without.

| | Power saver | Balanced | Performance | Balanced, no fixes |
|---|---|---|---|---|
| tuned / EPP / turbo | powersave / power / **no_turbo=1** | balanced-battery / balance_power / on | throughput-performance / performance / on, **min_perf_pct=100** | balanced-battery |
| Video only: laptop W | 11.3 | 11.3 | **20.6** | 13.3 |
| Video only: Pkg W | 4.44 | 4.41 | 9.82 | 5.39 |
| All 16 cores: score MB/s | 22,707 | 26,576 | 27,623 | 26,238 |
| All cores: Pkg W / fastest core | 15.0 / 1.99 GHz | 17.9 / 2.31 GHz | 20.1 / 2.28 GHz | 18.3 / 2.33 GHz |
| All cores: laptop W | 23.2 | 26.5 | 29.5 | 27.5 |
| 1 core: score MB/s / fastest core | 1,836 / 1.99 GHz | 3,557 / 3.87 GHz | 3,756 / 4.03 GHz | 3,188 / 3.46 GHz |
| Max CPU temp / fan max | 52 °C / 2,239 rpm | 66 °C / 3,049 rpm | 58 °C / 2,685 rpm | 55 °C / 2,516 rpm |
| Thermal throttle events | 0 | 0 | 0 | 0 |

Findings:
- **On battery the CPU is capped at ~18–20 W package / ~2.3 GHz all-core and ~3.5–4.0 GHz single-core in every mode**, with low temperatures, no thermal throttling, and RAPL PL1/PL2 = 90/90 W (MSR and MMIO). The cap is not the power mode and not Linux. Most likely the EC/BIOS limits power on battery (user agrees). To verify later: MSR 0x64F perf-limit reasons under load + the same test on the charger.
- Performance mode on battery: +4 % all-core score for **+9 W with just a video** (min_perf_pct=100 keeps all cores at high clocks). Not useful on battery.
- Power saver disables turbo by design (Fedora tuned `powersave`: boost=0): −15 % all-core, −48 % single-core.
- **The awake fixes do not reduce performance** (balanced 26,576 with fixes vs 26,238 without, within noise) and **save 2 W while watching video** (11.3 vs 13.3 W, Pkg 4.41 vs 5.39 W).
- Video playback: GPU busy only ~12 %, package ~4.4 W → hardware decoding is working.

## 26. Long real sleep WITH fixes: armed 24 Dec 12:28:24
`scripts/longsleep.sh` runs as the transient unit `powershock-longsleep` (gone at reboot). It removed the Ethernet and stopped HPET (v3 table active), enabled pm_debug_messages, and waits for the user's lid close (KDE default action: s2idle sleep). It takes the battery baseline ≤5 s before the sleep starts, logs every wake-up (reason, battery, HPET/Ethernet state), and when the lid is opened writes the result (drain %/h and W, S0ix share, wake-ups) to `tests/longsleep_fixes.txt` and restores everything. At arming: battery 34 %, nothing plugged in, user away ~5 h.
### 26b. Result (lid opened 24 Dec 21:34)
- Slept 12:32:18 → 21:34:05 = **9.03 h**, one single sleep, **no wake-ups** except the final lid open (IRQ 9 = ACPI lid event). No failed suspends.
- Battery 34 % → 27 %: 2,176,000 → 1,728,000 µAh = 448 mAh = **7.0 % in 9.03 h = 0.78 %/h ≈ 0.75 W average** (gauge has 1 % steps → 6–8 % → 0.66–0.86 W).
- **Deepest sleep almost the whole time:** PMC slp_s0 counter 32,486 s of 32,514 s = **99.9 %**, and the substate counters show **S0i2.2** for 32,509 s on both PMCs.
- Note: the script's "hardware sleep 2421 s = 7.4 %" line is wrong. `suspend_stats/last_hw_sleep` and `total_hw_sleep` wrap at 2^32 µs (4,295 s): 32,514 − 7 × 4,295 ≈ 2,450 s. Use the 64-bit slp_s0 debugfs counter for long sleeps.
- After the restore: HPET running, Ethernet back, Wi-Fi reconnected.
- Meaning: from full, about 128 h (~5 days) of sleep; an 8 h night costs ~6 %. What remains (~0.75 W) is outside the SoC (RAM self-refresh on DDR5 SO-DIMMs, EC, USB-C controllers, Wi-Fi standby, etc.). Comparison still needed: the same sleep without the fixes (normal boot).

## 27. Component status vs expected behaviour (24 Dec 21:45, compiled from §11–§26; nothing new measured)
Expected: off/low-power when idle, unused or sleeping; on immediately when used. ✅ correct, ❌ wrong (bug), ⚠️ works but costs power / limited, — not applicable, ? not tested.

| Component | Sleeping (lid closed) | Awake idle, screen on | Awake idle, screen off | While working (unused → off, used → on) |
|---|---|---|---|---|
| **NVMe SSD** (Kingston NV3) | ❌ slot never powered off (BIOS Storage-D3 + `Return(Zero)` bug) → no S0ix. Fixed by SSDT16 v3 (test) | ❌ asks for 4 µs latency (LTR) → blocks deep rest. Workaround: LTR ignore | ❌ same | ✅ own idle states (PS3) between accesses, full speed when used |
| **Ethernet** (Motorcomm YT6801) | ❌ never leaves full power (driver has no power management) → blocks deep sleep. Workaround: remove | ❌ always on → blocks deep rest | ❌ same | ❌ always on, even without a cable. ✅ cable detected, works; Wake-on-LAN off |
| **HPET timer** (platform) | ❌ BIOS leaves it running, Linux never stops it → blocks deepest sleep. Workaround: stop it | ✅ no measurable effect | ✅ no measurable effect | — |
| **CPU** (Core Ultra 7 255H) | ✅ deepest level (S0i2.2) once the 3 above are fixed | ✅ deep rest once SSD+Ethernet fixed | ✅ same | ⚠️ on battery capped at ~20 W / 2.3 GHz all-core, ~3.5–4 GHz single-core (max 5.1 GHz) in every mode; not heat. Likely EC/BIOS battery limit (to confirm on the charger) |
| **Graphics / display** | ✅ | ✅ graphics engine asleep ~100 %, panel self-refresh (PSR2), DC6 | ✅ | ✅ hardware video decoding (video: GPU ~12 % busy) |
| **Wi-Fi** | ✅ (s2idle); reconnects after wake | ✅ power save on | ✅ | ✅ |
| **Bluetooth** | ✅ (off) | ✅ (off) | ✅ (off) | ? not tested switched on |
| **Audio** (+ wired headphones) | ✅ | ✅ off | ✅ off | ✅ on instantly, off 10–25 s after sound stops; headphones change nothing |
| **SD card reader** (GL9767) | ✅ doesn't block | ⚠️ never switches off (driver), but link power saving makes it ~free | ⚠️ same | ? card not tested. Never remove it from the system (kills its link power saving until reboot) |
| **USB controllers, webcam, internal hubs** | ✅ | ✅ off 99–100 % | ✅ | ✅ |
| **Thunderbolt / USB-C** | ✅ | ✅ off ~99 % | ✅ | ? nothing tested on USB-C (monitor/dock) |
| **NPU, ME, other small controllers** | ✅ | ✅ off 97–100 % | ✅ | ✅ |
| **Fans** (EC) | ✅ | ✅ 0 rpm when cool | ✅ | ✅ spin up under load (thermald crash at boot: cosmetic) |
| **Shut down** | ✅ < 1 % in 9 h | — | — | — |

External devices (Linux default: USB devices other than hubs are kept "always on" unless something allows power saving):

| Device | Sleeping | Awake idle | While working |
|---|---|---|---|
| Charger | ✅ (one level less deep, S0i2.1: harmless on wall power) | ✅ | ✅ (Fedora switches to a faster mode on AC, by design) |
| Ethernet cable | ✅ (with the workaround) | ✅ no extra cost | ✅ (100 Mb/s: cable / other end) |
| USB stick | ✅ | ⚠️ never sleeps, ~+0.4 W | ⚠️ same |
| USB hard drive | ✅ | ⚠️ never sleeps, **~+4.4 W** (logged, no action) | ⚠️ same |
| Logitech mouse receiver | ✅ (moving the mouse wakes the laptop) | ❌ always on → **blocks deep rest** (+0.7 W CPU) | ❌ same |
| Wired headphones | ✅ | ✅ | ✅ |
| External monitor | ? | ? | ? |

Real bugs (cause → owner → status):
1. SSD slot never powered off in sleep: BIOS "Storage D3" setting ≠ 2 + `Return (Zero)` in `RP11.PXSX._S0W` → **Slimbook BIOS** → fixed by SSDT16 v3 (test boot only); proper fix = BIOS update.
2. Ethernet always on (sleep and awake): `dwmac-motorcomm` driver has no runtime/system PM → **Linux driver** (+ BIOS: ASPM off) → workaround remove/rescan; permanent fix to build.
3. HPET left running: **BIOS** leaves ENABLE_CNF=1, **Linux** never clears it → workaround stop at boot; permanent fix to build.
4. SSD asks for 4 µs latency while idle → **SSD firmware** (Kingston NV3) → workaround LTR ignore (check side effects before making it permanent).
5. Logitech receiver keeps USB polling → **Linux default USB policy** → possible fix: allow autosuspend (test first-movement lag).
6. CPU capped on battery (~20 W) → probably **EC/BIOS** → not yet confirmed (MSR 0x64F + test on the charger).
Not bugs but worth knowing: Performance mode on battery wastes ~9 W (Fedora's server-style profile); Power saver turns turbo off (by design); USB drives never sleep (Linux default); S3 "deep" sleep breaks Wi-Fi (don't use; s2idle is the default and works).

## 28. Logitech receiver investigation (24 Dec ~21:55, v3 boot, read-only so far)
- Device 3-5.2 = Logitech Unifying receiver 046d:c52b (paired mouse: Logitech M325), USB full-speed 12 Mb/s, behind the internal USB2 hub 3-5, on xHCI 00:14.0.
- Three HID interfaces, all `usbhid` (+ `logitech-djreceiver`), each with an interrupt-IN endpoint: keyboard 8 ms, mouse **2 ms**, HID++ **2 ms**. While the device is active and opened (by KWin/libinput), the xHCI controller polls it every 2 ms, i.e. 500 times a second, without CPU interrupts. That constant memory/DMA activity keeps the package out of PC8/PC10 (§24: PC10 58 % → 0 % when plugged in).
- `power/control=on` → runtime autosuspend not allowed. That's the Linux default for USB devices other than hubs. No udev/hwdb rule sets it to `auto` (no ID_AUTOSUSPEND; systemd's autosuspend hwdb doesn't list Logitech receivers, and TLP excludes input devices by default because of lag complaints).
- The receiver supports remote wakeup (bmAttributes 0xa0) and all three interfaces support autosuspend (`supports_autosuspend=1`). So it can sleep after `autosuspend_delay` (2,000 ms) without input and wake on mouse movement. Cost: the first movement after a pause waits for the USB resume (≥20 ms by USB spec, plus host handling).
- `power/wakeup` (wake from system sleep) was `enabled` at the first plug-in and `disabled` after re-plugging (§24); runtime autosuspend is unaffected by that flag.
- Next: temporary test with `power/control=auto` → measure deep rest, the resume time (runtime-PM trace) and the user's feel for lag.

## 29. Working + full-power test ON THE CHARGER (24 Dec 21:50–22:09, v3 boot, same 4 rounds as §25, `scripts/work_test_ac.sh`, log `tests/work_test_ac.txt`)
"laptop W" lines in that log are invalid on the charger (they show battery charging power, ~34.8 W). Harmless `wait: pid ... is not a child` messages are a script quirk.

| | Power saver | Balanced | Performance | Balanced, no fixes |
|---|---|---|---|---|
| tuned on AC | powersave (no_turbo=1) | balanced (EPP balance_performance) | throughput-performance (min_perf 100) | balanced |
| Video only: Pkg W | 5.01 | 5.01 | 11.06 | 6.28 |
| All 16 cores: score MB/s (battery §25) | 22,617 (22,707) | **26,707 (26,576)** | **40,622 (27,623)** | 26,805 (26,238) |
| All cores: Pkg W / fastest core | 15.2 / 1.99 GHz | 18.9 / 2.29 GHz | **30.3 / 3.29 GHz** | 20.3 / 2.29 GHz |
| 1 core: score / fastest core (battery) | 1,838 / 2.0 GHz | **4,615 / 5.01 GHz** (3,557 / 3.87) | 4,111 / 4.46 GHz (3,756 / 4.03) | 4,678 / 5.08 GHz (3,188 / 3.46) |
| Max CPU temp | 53 °C | 68 °C | 69 °C | 69 °C |
| Thermal throttle events | 0 | 0 | 0 | 0 |

Limit-reason register (MSR 0x64F, log bits cleared before each heavy run): during all-core runs `PL1`/`PL2` (and `max-turbo`, `other`) get logged even though RAPL shows PL1/PL2 = 90 W. `PROCHOT` was logged earlier this boot (the battery tests) and never during these charger runs.

Findings (corrects §25's "battery cap in every mode"):
- **Single core is limited on battery**: 5.0–5.1 GHz on the charger vs 3.5–4.0 GHz on battery (+30 % score).
- **Performance mode is limited on battery**: all-core 30 W / 3.3 GHz on the charger (score 40,622) vs 20 W / 2.3 GHz on battery (27,623), i.e. +47 %.
- **Balanced all-core is the same on battery and charger** (~19 W, 2.3 GHz, ~26,700). That cap comes from Balanced itself (EPP/EPB choices), not from the battery. For heavy multi-core work: Performance mode on the charger = +52 % over Balanced.
- Even Performance on the charger stops at ~30 W / 3.3 GHz at 67 °C with no thermal throttling: a power limit below the 90 W Linux shows is enforced (the firmware's real sustained limit; Intel base power for the 255H is 28 W).
- PROCHOT (an EC-forced slowdown) was seen only in the battery session → consistent with the EC limiting on battery.
- The fixes cost no performance on the charger either (26,707 vs 26,805; 4,615 vs 4,678) and save ~1.3 W package during video.
- Open (later, optional): which knob (EPP or EPB) holds Balanced all-core at ~19 W; whether the EC battery limit can be changed (Slimbook tools / BIOS).

## 30. Long real sleep WITHOUT fixes (comparison): armed 24 Dec 23:07:06
Normal boot (23:05:29): original SSDT16 (rev 0x1000, `Return (Zero)`), HPET running, Ethernet present. `scripts/longsleep.sh nofix` runs as `powershock-longsleep` and only measures (it turns on pm_debug_messages / warn_on_s0ix_failures, both reset at the end). Log: `tests/longsleep_nofix.txt`. At arming: 70 %, the charger and the Logitech receiver were still plugged in; the user unplugs everything before closing the lid (the baseline is taken ≤5 s before the sleep and records AC).
### 30b. Result (lid opened 25 Dec 11:03)
- Slept 23:09:32 → 11:03:45 = **11.91 h**, one sleep, no wake-ups except the final lid open, no failed suspends. On battery, nothing plugged in.
- Battery 70 % → 37 %: 4,480,000 → 2,368,000 µAh = 2,112 mAh = **33 % in 11.91 h = 2.77 %/h ≈ 2.79 W**.
- **Deep sleep 0 %**: slp_s0 counter +0 s; kernel: "CPU did not enter Package C10!!! (Package C10 cnt=0x0)". The substate counters didn't move (note: they are PMC hardware counters and are not reset by a reboot, which is why they still show yesterday's totals).

### 30c. Sleep: fixes vs no fixes (same laptop, nothing plugged in, lid closed, battery)
| | Without fixes (§30b) | With fixes (§26b) |
|---|---|---|
| Duration | 11.91 h | 9.03 h |
| Drain | **2.77 %/h ≈ 2.79 W** | **0.78 %/h ≈ 0.75 W** |
| Deep sleep (S0ix) | 0 % (no PC10 at all) | 99.9 % (S0i2.2) |
| An 8 h night costs | ~22 % | ~6 % |
| Full battery lasts asleep | ~1.5 days | ~5 days |
→ The three fixes (SSD slot RTD3 via SSDT16 v3, Ethernet off, HPET stopped) cut sleep drain by **72 % (3.6× less)**. Proven with long real sleeps.

## 31. Logitech receiver autosuspend test (25 Dec 11:08–11:17, normal boot, `scripts/mouse_test.sh`, log `tests/mouse_test.txt`)
(A first attempt at 11:06 was stopped by the user because the instructions came with the start; the script restored everything.)
Part 1, screen off, SSD LTR ignored + Ethernet off, battery:
| | Receiver always on (default) | Receiver autosuspend allowed (2 s delay) |
|---|---|---|
| Receiver asleep | 0 % | 99 % (hub 3-5 and xHCI 14.0 also suspended) |
| pc10 | **0 %** (pc2 36 %, pc6 39 %) | **55 %** |
| PkgWatt | 3.53 | **2.40** |
| Laptop | 3.3 W | **2.6 W** |
→ Proven: the always-on receiver is what blocks deep rest; with autosuspend, deep rest returns and the laptop saves ~0.7 W.

Part 2, feel test (user, ~5 min): **the user felt ~2–3 s of lag** on the first movement after a pause (touchpad: only a tiny, normal lag).
Runtime-PM trace (rpm events for 3-5.1): 46 suspends, several wakes; **host-side USB resume takes ~11–12 ms** per wake (rpm_resume → return). So the Linux/USB part of the wake is ~0.01 s; the remaining ~2–3 s happens before the host is woken or in the receiver↔mouse radio link (receiver radio duty-cycling in USB suspend and/or the M325 re-linking). Not yet pinned down exactly (would need input-event timestamps vs the resume time).
Receiver restored to `power/control=on` at 11:17:19; trace off.
Touchpad: I2C-HID (UNIW0001) on LPSS I2C 00:15.3 (suspended ~97 %); it signals through a GPIO interrupt line, so its wake adds essentially no lag.
- **Decision (user, 25 Dec):** keep the receiver always on (Linux default, no lag); the user unplugs it when not using the mouse. No autosuspend fix.

## 32. Choosing permanent fixes (25 Dec): source-level checks
User wants each fix as close to the source as possible, without complex or risky work. Ethernet is used occasionally and must work automatically (no toggling, no BIOS trips).
- **SSD firmware:** SNV3S500G runs SDU00103; Fedora's fwupd/LVFS lists **no newer firmware** (refreshed 25 Dec). → no source fix for the 4 µs LTR via firmware; fallback is ltr_ignore at boot after a safety test.
- **BIOS:** fwupd shows "System Firmware" (SLIMBOOK) version 111, **no update published** on LVFS.
- **Logitech Unifying receiver:** firmware RQR12.03_B0025; LVFS offers RQR12.07/12.08/12.10 (newer ones fix known wireless keystroke-injection security holes). Unknown whether they change wake latency.
- **Reboot-to-firmware-setup:** supported (`bootctl reboot-to-firmware` → supported). The user will check the BIOS menus for HPET / Onboard LAN / Storage D3 options.
- **Ethernet link power saving:** both ends support ASPM L1 + L1.1 + L1.2 (L1SubCap all +, LTR+), but everything is **disabled** (port 1c.0 and device 2c:00.0: LnkCtl "ASPM Disabled", L1SubCtl1 all −). If enabling L1.2 lets the package reach PC10 (awake) and S0ix (sleep) with the Ethernet still present, it is a clean, automatic fix (cable detection keeps working). To test: temporary ASPM enable, deep-rest measurement, cable/traffic stability, short sleep.
- thermald: exits at every boot ("Unsupported cpu model" for Arrow Lake; "THD engine init failed"). No power effect; the EC handles thermals. Clean option: disable the service.

## 33. Ethernet ASPM test (25 Dec 11:38–11:42, normal boot, battery, SSD LTR ignored, no cable; `scripts/eth_aspm_test.sh`, log `tests/eth_aspm_test.txt`)
| Screen off | ASPM off (default) | ASPM L1+L1.1+L1.2 on | ASPM on + LTR of all PMC0 south ports ignored |
|---|---|---|---|
| pc10 | 0 % (pc2 78 %) | **0 %** (pc2 70 %) | **0 %** (pc2 73 %) |
| PkgWatt | 3.26 | 2.87 | 2.93 |
- The per-link sysfs writes had no effect (policy "default" keeps the BIOS state); ASPM was enabled with the global policy `powersupersave`, and both ends then showed L1 + L1.1 + L1.2 enabled.
- ASPM saves ~0.4 W package but **does not let the package reach PC10** while the YT6801 is present, and **the LTR is not the blocker** either (ignoring every PMC0 south-port LTR changed nothing). Live unmet requirements include `SPB_PGD0_PG_STS` (that south-port group can't power-gate) plus the usual awake items. Most likely the MAC/driver keeps the device busy (DMA activity keeps the link out of L1.2). A real fix needs runtime PM in the `dwmac-motorcomm`/stmmac driver (kernel work; out of scope).
- Part 2 (cable stability/latency with ASPM) skipped: ASPM won't be adopted.
- Restored 11:42: policy default, link ASPM off, SSD LTR not ignored.
→ Ethernet cannot stay present without blocking deep rest. Remaining automatic options: (A) remove only around sleep; (B) Ethernet present only on the charger, removed on battery and during sleep; (C) leave it on while awake.

## 34. Permanent-fix plan and open decisions (25 Dec ~11:50)
User's order: mouse test (done, §31) → permanent fixes → power-mode tweaks → Slimbook report. Principle: fix as close to the source as possible, without complex or risky work. Every install waits for the user's go, and each one must be easy to undo.

| # | Problem | Source-level option | Chosen / proposed fix | Status |
|---|---|---|---|---|
| 1 | SSD slot not powered off in sleep (BIOS STD3 + `Return (Zero)`) | Slimbook BIOS fix (report). A BIOS "Storage D3" switch alone likely won't do it because of the second bug | Load SSDT16 v3 at every boot through Fedora's dracut ACPI-override mechanism (corrects the table before Linux uses it). Linux skips it automatically if a BIOS update ships a higher OEM revision; plus a boot check that warns if the BIOS version changes from N.1.17GOS11 | proposed, waiting for go |
| 2 | HPET left running | A BIOS menu "HPET / High Precision Timer: Disabled", if present | Else: a systemd oneshot that stops the counter at boot (checks HPET isn't in use) | user will check the BIOS menu |
| 3 | Ethernet always on (driver has no runtime PM; ASPM doesn't help, §33) | Driver fix (kernel work) | Options, all automatic: **A** removed only around sleep (+1.5–3 W awake on battery); **B (recommended)** present only on the charger, removed on battery and during sleep, plus a manual on-command for cable-on-battery; **C** on while awake, sleep fix only for the others | **user to choose A/B/C** |
| 4 | SSD 4 µs LTR blocks awake deep rest | SSD firmware: none newer on LVFS (SDU00103) | ltr_ignore (by name) at boot, after a heavy-disk safety test (latency, errors, AER) | after the safety test |
| 5 | /boot test files | — | delete after #1 is permanent | later |
| 6 | thermald exits at boot (Arrow Lake unsupported) | — | optional: disable the service (no power effect) | optional |

Kernel-level options for the Ethernet (explained to the user): (1) report to the `dwmac-motorcomm` author / netdev: no risk, slow; (2) TUXEDO's out-of-tree yt6801 driver (DKMS): medium effort and risk, unknown whether it adds power management, research first; (3) write our own runtime-PM patch: high effort and risk (weeks; crashes on sleep/wake possible). Recommendation: B now + report (1); research (2) only if the user wants.
BIOS check: the user will reboot into firmware setup (`bootctl reboot-to-firmware true`, supported) and look for HPET / Onboard LAN / Storage D3 options. Look only, change nothing, take photos.
Side note: the Logitech receiver firmware is RQR12.03 (LVFS has up to RQR12.10, with security fixes); update optional.
Additions after an independent review by another agent (25 Dec), checked:
- Correct and adopted: the ACPI override is applied by the kernel before any userspace check can run, and a BIOS update may keep OEM revision ≤ 0x1003. So **rule: remove the SSDT16 override (and rebuild the initramfs) before flashing any BIOS update.** A boot check can only warn afterwards (I had said earlier that a check could "turn it off if the BIOS changes"; that was imprecise, it can only act from the following boot). Secure Boot on → lockdown ignores the initrd override and blocks /dev/mem (HPET fix), so sleep gets worse but nothing breaks.
- Correct and adopted: HPET boot task must verify the clocksource isn't hpet and the timer is unused before clearing GEN_CONF bit 0 (already planned); prefer a BIOS toggle if one exists.
- Correct and adopted (final housekeeping): remove the temporary passwordless-sudo file `/etc/sudoers.d/powershock-tmp` when the work is finished; delete /boot/acpitest-*.
- Not verified, do not rely on it yet: the claim that an out-of-tree yt6801 driver "puts the chip in D3cold with no cable and wakes it on plug-in" on this model. That needs research (source code + build on kernel 7.3) before any decision.
- Caution: the logs contain the hostname/user name and home paths; only commit/push them if the user asks, and only to a private place.

## 35. TUXEDO out-of-tree yt6801 driver: source review (25 Dec, read-only; nothing built or installed)
Source: gitlab.com/tuxedocomputers/development/packages/tuxedo-yt6801 (vendor Motorcomm "fuxi" driver, v1.0.31, last commit 2026-10-21; DKMS package `yt6801`, replaces in-tree `dwmac-motorcomm`). Upstream submission of this driver was paused by Motorcomm in Sept 2025; the in-tree driver is the stmmac glue (v6 series, 2026).
Findings from the code:
- **No runtime PM.** No `pm_runtime_*` at all. `pci_set_power_state(D3hot)` only in system suspend (`fxgmac_suspend`) and power-off (`fxgmac_shutdown`). While awake the chip stays in D0 with or without a cable. **The claim that it "puts the chip in D3cold with no cable and wakes it on plug-in" is not supported by the source.**
- Its only idle saving: 20 s after link-down, `fxgmac_aspm_config_work` enables ASPM L1 + L1.1 + L1.2 + LTR from the device side ("NIC set aspm at link down"). That's the same state tested in §33, which left PC10 at 0 % even with all south-port LTRs ignored.
- Extra activity: a PHY link-poll kernel timer every 0.5 s (`fxgmac_phy_link_poll`, register reads over PCIe), plus 5 s loopback-check work. That's at least as busy as the in-tree driver.
- Kbuild's board check uses `$(cat …)` (Make syntax, never runs), so ASPM/loopback flags are always compiled in; on Executive-14-UC2 they'd be on anyway.
→ Conclusion: the TUXEDO driver would not let the package reach PC10 while the Ethernet is present, and it adds DKMS maintenance and possible breakage after kernel updates. Not adopted. Proper fix = runtime PM (D3 when link down, PHY interrupt wake) in the in-tree driver → bug report upstream.
Not tested empirically (would need kernel-devel + building/loading an out-of-tree module); the code evidence is direct.
§35 cross-check with the other agent's review (same source, commit 3cda03b):
- Correction to §35: the driver's link-down "ASPM" work writes only the chip's internal low-power registers. It re-enables config-space ASPM only if the BIOS had it on (`fxgmac_pcie_init`, it restores the saved LnkCtl value), and this BIOS leaves it off. So it does *less* than our §33 test, not the same. The conclusion is unchanged.
- Confirmed: Wake-on-LAN defaults to magic packet (`fuxi-gmac-common.c:89`), and then system suspend uses `pci_prepare_to_sleep` instead of plain D3hot.
- Not verified by me (reported by the other agent): TUXEDO issue #60 (link sometimes doesn't recover after resume), #69 (fails to build on Linux 7.4, `ndo_do_ioctl` removed), and **omarchy-pkgs PR #5711**: a ~1000-line stmmac/dwmac-motorcomm runtime-PM patch, reportedly tested on this exact model, that puts 2c:00.0 + 00:1c.0 into D3cold 10 s after unplug and polls the PHY every 5 s for re-plug. If true, that's the real fix; worth watching and citing in the upstream bug report. Not to be applied (would need a custom kernel).

## 36. User decision (25 Dec ~12:30): fix set to install later (not now)
- SSDT16 v3 table (dracut acpi_override) + boot tasks (HPET stop; SSD LTR ignore after the safety test) + Ethernet **option B**: automatic on the charger, off on battery and during sleep, plus an "Ethernet on" button/command for cable use on battery. (Interpretation of "ethernet switch on button", to confirm when installing.)
- TUXEDO driver: rejected. Upstream bug report: to do (with the Slimbook report phase); mention omarchy PR #5711.
- Still pending before installing: BIOS menu look-only check (HPET / Storage D3 / LAN options), SSD heavy-disk safety test.

## 37. BIOS menu check (25 Dec, look only, nothing changed)
No HPET, Storage D3/RTD3, onboard LAN, ASPM or C-state options in the Slimbook BIOS (N.1.17GOS11). The only related option is "Wake on LAN". It doesn't affect any of the found problems: the Ethernet blocks deep rest whether or not WoL is set, and shut-down drain is already < 0.1 W (§19). → HPET fix must be the boot task; SSD slot fix must be the v3 table; both are BIOS bugs for the Slimbook report.

## 38. SSD safety test for ignoring the NVMe LTR, run 1 (25 Dec 20:19–20:23, normal boot, charger, Ethernet removed during the test; `scripts/ssd_safety_test.sh` + `scripts/ssd_io.py`, log `tests/ssd_safety_test.txt`)
| | A: LTR respected (stock) | B: LTR ignored (the fix) |
|---|---|---|
| random 4K reads, bursty (0–20 ms gaps), 45 s | p50 452 µs, p99 771, p99.9 908, max 988 µs, >1 ms: 0 | p50 497, p99 836, p99.9 1498, max 1849 µs, >1 ms: 6 of 4262 |
| 4K write + fdatasync, bursty, 30 s | p50 2.07 ms, p99 2.70, max 10.6 ms | p50 2.12 ms, p99 2.75, max 6.8 ms |
| 4 GB write / read back | 1003 / 1121 MB/s, data check OK | 1014 / 1139 MB/s, data check OK |
| package during bursty parts | Busy 10 %, pc10 0 %, 10.1 W | Busy 9 %, pc10 0 %, 9.6 W |
- Errors: AER 0/0/0 before and after, SMART critical_warning 0, media_errors 0, error-log entries 0, no nvme/AER/btrfs kernel messages. Ethernet restored, LTR restored, test files deleted.
- **Limitation: PC10 was never reached** (the user was active: Firefox + another agent ≈ 10 % busy, 10 W package, confirmed right after). So run 1 proves no harm to throughput, data integrity or errors, and only a small tail-latency rise (worst read 1.8 ms vs 1.0 ms), but it did **not** exercise the risky case: SSD I/O while the package sits in PC10. A run 2 with the laptop idle (screen off, hands off) is needed before making fix 4 permanent.

### 38b. SSD safety test run 2: idle, screen off, hands off (25 Dec 20:30–20:33, charger, Ethernet removed; `ssd_safety_test.sh idle`)
| | A: LTR respected | B: LTR ignored |
|---|---|---|
| package during bursty I/O | Busy 0.8 %, pc2 61 %, pc6/8/10 0 %, 3.99 W | Busy 1.3 %, pc2 43 %, **pc6 6.3 / pc8 3.6 / pc10 3.2 %**, 4.27 W |
| random 4K reads (0–20 ms gaps) | p50 486 µs, p90 554, p99 687, max 1253 µs; >1 ms: 2 of 4309 | p50 618, **p90 1080**, p99 1194, max 1333 µs; >1 ms: **1175 of 4129 (28 %)** |
| 4K write + fdatasync | p50 1.85 ms, p90 2.09, p99 2.32, max 6.4 ms; >10 ms: 0 | p50 2.82, **p90 10.3, p99 12.9, max 14.3 ms; >10 ms: 230 of 2032 (11 %)** |
- No errors: AER 0/0/0, SMART unchanged (critical_warning 0, media_errors 0, error-log 0), no kernel messages. Restored.
- **Finding: ignoring the LTR is safe (no errors, no data problems), but when the laptop is otherwise idle it makes small disk operations slower**, because the package now enters deep states between requests and each completion waits for the package to wake (the LTR exists to prevent exactly that). Reads +0.1–0.5 ms; ~1 in 9 small synced writes takes 10–14 ms instead of ~2 ms. Under active use (run 1, ~10 % busy) there was almost no change. All delays are milliseconds, well below what a person can feel, but measurable. Small synced writes got about 20 % fewer done in the same time (2032 vs 2467 in 30 s).
- Benefit (from §16b/§16c, with the Ethernet off and the SSD request ignored, vs Ethernet off alone ≈ stock): awake idle screen off ~4.6 → 2.8 W, screen on ~7.7 → 6.1 W, i.e. **~1.5–2 W**, most of the awake saving.
- On the charger the Ethernet is present (option B), which blocks deep rest anyway, so ignoring the LTR there brings no saving, only the latency. → If adopted, tie it to battery (same trigger as the Ethernet rule). **User to decide.**
- **User decision (25 Dec ~20:45): apply the SSD LTR ignore, always on (boot task), not battery-only.** Reasoning agreed with the user: the delay only appears when the laptop is idle with small background I/O (nobody waiting); active use (§38 run 1) and busy background jobs keep the package awake, and sleep freezes all tasks. On the charger the Ethernet (present under option B) already prevents deep package states, so the delay can't really occur there, and §16b showed ~0.6 W package saving even with the Ethernet on.
- Open check for install: does the PMC keep the ignore bit across s2idle? The kernel's suspend path saves and restores the ltr_ignore register (`pmc_core_ltr_ignore_all`/`_restore_all`), so it should; not yet verified on this machine. → Re-apply it (idempotent, milliseconds) in the after-wake hook anyway, and verify once during install.

## 39. Permanent fixes installed (25 Dec ~21:00–21:30). Files + undo: `~/powershock/fixes/installed/README.md`, `uninstall.sh`
- **Boot entry "Fedora 45 (Linux 7.3.10) · power fixes"**: first in the menu and default (`saved_entry=…-powershock`). Extra initrd `/boot/powershock-ssdt16-v3.cpio` (= tested v3 cpio, sha ca9183b2…) + kernel option `powershock=on`. A kernel-install plugin (`/etc/kernel/install.d/95-powershock-entry.install`) re-points it to the newest kernel and keeps it the default on kernel add/remove. **Normal Fedora entries untouched (stock)**, per the user's choice. (An earlier dracut-based variant was installed briefly but never built into any initramfs and was removed.)
- Tasks act only with `powershock=on`: `powershock-boot.service` (BIOS/table check, HPET stop, SSD LTR ignore), `powershock-ethernet-auto.service` + udev charger rule, `powershock-sleep.service` (Ethernet off before sleep; after wake: SSD re-apply, Ethernet on if charging), "Ethernet on" button (polkit, no password) and a login warning (BIOS changed / table inactive).
- Ran once now (stock boot, manually): HPET stopped, SSD LTR ignored. Table fix: inactive until the restart.
- Kept until the post-restart check: old test entry `…-acpitest.conf` + `/boot/acpitest-ssdt16.cpio`.
- To verify after the restart: table active, HPET stopped, LTR ignored, Ethernet follows the charger (plug/unplug), button works, a real sleep reaches S0i2.2, Ethernet back after wake on the charger.

## 40. Post-install verification (25 Dec 21:10–21:17, booted "Fedora 45 (Linux 7.3.10) · power fixes"; `scripts/verify_fixes.sh`, log `tests/verify_fixes.txt`)
- Check: kernel "Table Upgrade: override [SSDT-ALASKA-ArlH_Rvp]"; table active; HPET stopped; SSD LTR ignored (index 41); services enabled, 0 failed units; SD reader ASPM L1 untouched; default entry = powershock.
- Charger unplugged → Ethernet removed automatically (port D3cold), Wi-Fi stayed connected. ✓ (The cable was plugged in, at 100 Mb/s.)
- Awake idle, battery, screen off 40 s: **laptop 2.5 W**, package 2.39 W, **PC10 58.8 %** (pc8 8.8, pc6 4.4). ✓ Matches §16c (2.8 W).
- Real sleep through systemd (`systemctl suspend`, RTC wake after 90 s), battery: **S0ix 84 s of ~90 s, S0i2.2**, success +1, fail 0. Sleep hook ran; **SSD LTR ignore survived the sleep** ("already ignored") → open question from §38b answered. Ethernet stayed off after wake (battery). ✓
- Charger plugged back → Ethernet came back automatically (user confirmed; "Ethernet on" logged). ✓
- Real sleep on the charger (90 s): **S0ix 81 s of ~90 s, S0i2.1** (the usual on-charger level), success +1. Hooks: "Ethernet off (port D3cold)" before sleep → "Ethernet on" after wake; the wired connection reconnected by itself. ✓
→ **All fixes verified working.** Not yet tried: the "Ethernet on" button on battery (optional). Next: delete the old test entry + /boot/acpitest-ssdt16.cpio (needs the user's go), then power modes, Slimbook report, remove the temporary passwordless sudo at the very end.
- 25 Dec 21:25: deleted the old test entry (…-acpitest.conf) and /boot/acpitest-ssdt16.cpio (user's go). Boot menu: power-fixes entry first + default, then the stock entries.
- 25 Dec ~21:40: added manual Ethernet switch ~/ethernet-switch.sh (toggle/on/off/status) + powershock-ethernet-off.service; polkit allows starting the on/off services without a password; manual on/off work in any boot entry. Not yet tried by the user.

## 41. Power modes: what controls performance (25 Dec ~21:45, read-only)
**Layer 1, Fedora power modes = tuned profiles via tuned-ppd** (`/etc/tuned/ppd.conf`: power-saver→powersave, balanced→balanced (AC) / balanced-battery (battery), performance→throughput-performance):
| | powersave | balanced-battery | balanced (AC) | throughput-performance |
|---|---|---|---|---|
| turbo (boost) | **off** (P-cores max 2.0 GHz, E 1.4, LP-E 0.7) | on | on | on |
| EPP | power | balance_power | balance_performance | performance |
| EPB | power (15) | normal | normal | performance |
| min_perf_pct | default | default | default | **100** (cores never drop below max non-turbo) |
| other | Wi-Fi powersave + USB autosuspend (script), dirty_writeback 15 s, nmi_watchdog 0 | panel_power_savings=1 | audio timeout 10 s | swappiness 10, readahead 4096, dirty 40 %/10 % |
No effect on this laptop: `platform_profile` (absent), `panel_power_savings` (amdgpu only), radeon, SATA ALPM (no SATA). **No mode touches the GPU or RAM.** dynamic_tuning=0.
**Layer 2, Slimbook EC modes** (Slimbook's `qc71_laptop` driver, akmod `slimbook-qc71` 1.3.1; `/sys/devices/platform/qc71_laptop/`): `performance_mode` 1 = Silent, 2 = Normal, 3 = Turbo (EC FAN_CTRL bits 7/4); `custom_tdp` = EC PL1/PL2/PL4 bytes (0x783–0x785; 0 0 0 = off). A hardware perf-mode key exists (EC events 0xb0/0xbc, logged as "change perf mode"). **Current: performance_mode=1 = SILENT**, custom TDP off. No "change perf mode" event in the journal since 18 Dec → **every performance test so far (§25, §29) most likely ran in Silent mode**, which would explain the ~30 W ceiling on the charger with PL1/PL2 limit-reason bits set while RAPL (MSR and MMIO) says 90 W (the EC likely applies its own lower limit, e.g. via PECI).
**Layer 3, hardware:** RAPL PL1 90 W / PL2 90 W / peak 229 W (slimbookctl agrees). CPU 0.4–5.1 GHz. iGPU (i915) 100 MHz (min setting) / RPn 800 – RP0 2250 MHz, boost 2250; it shares the package power budget. RAM 2×16 GB DDR5-5600 (A-DATA), fixed by BIOS (SAGV not OS-controlled).
Current Fedora mode at the time of reading: power-saver (no_turbo=1), on the charger.
Next: test EC Silent vs Normal vs Turbo under full load on the charger (needs the user's go: fans get loud).

## 42. Slimbook EC mode × Fedora mode, full load on the charger (25 Dec 21:46–22:03; `scripts/ecmode_test.sh`, log `tests/ecmode_test.txt`)
All cores = 60 s `openssl speed -multi 16 sha256`; one core = 20 s pinned to cpu5 (P-core). W = package (RAPL). Fan 2 reads 0 rpm throughout (single fan reported).
| Fedora + Slimbook | all-core sustained W | P / E GHz | all-core score MB/s | max °C | fan max rpm | one core avg GHz | one-core score |
|---|---|---|---|---|---|---|---|
| Performance + **Silent** | **32** (flat from t=0) | 3.23 / 3.08 | 41 272 | 66 | 3379 | 4.58 (max 5.1) | 4639 |
| Performance + **Normal** | **43** | 3.78 / 3.36 | 47 363 (+15 %) | 73 | 4303 | 5.09 | 4689 |
| Performance + **Turbo** | **48** | 3.99 / 3.55 | 49 880 (+21 %) | 77 | 4707 | 4.71 | 4691 |
| Balanced + Silent | 21 | 2.20 / 1.65 | 27 899 | 58 | 2764 | 2.92 | 2602 |
| Balanced + Normal | 20 | 2.23 / 1.66 | 27 374 | 68 | 2925 | 2.53 | 2274 |
| Balanced + Turbo | 20 | 2.29 / 1.70 | 26 031 | 56 | 2719 | 3.05 | 3041 |
| Power saver + Turbo | 17 | 1.95 / 1.47 (no turbo) | 22 414 | 54 | 2626 | 1.96 | 1838 |
Idle package power at round start: Performance 6.7–10.9 W (min_perf 100 %), Balanced 3.9–5.3 W, Power saver 5.6 W (user active, Ethernet on).
Findings:
- **The Slimbook EC mode is the power cap** (in Fedora Performance): Silent ≈ 33 W, Normal ≈ 44 W, Turbo ≈ 49 W sustained, flat from the first second (no PL2 burst), with PL1/PL2 limit-reason bits while RAPL MSR/MMIO stay at 90 W. Temperatures stay 66–77 °C → **power-limited, not heat-limited**. Turbo = +21 % all-core vs Silent, fan 3400 → 4700 rpm. Single-core reaches 5.1 GHz in every EC mode (score ≈ same).
- **Fedora Balanced caps itself at ~20 W / 2.2–2.3 GHz regardless of the EC mode**, and **single-core is ~35–50 % slower than in Performance** (avg 2.5–3.0 GHz, score 2274–3041 vs ~4660), even on the charger. So Balanced, the default, holds back both all-core and single-thread performance.
- Power saver: turbo off → 17 W, single-core −60 %.
- So far the EC mode was Silent for every earlier test (§25, §29): the "30 W ceiling" was Silent's cap.
→ Candidates for the power-mode tweak phase: (1) link Fedora modes to EC modes (Performance→Turbo or Normal; Balanced/Power saver→Silent for quiet); (2) a better Balanced that keeps full single-core turbo (e.g. EPP more performance-leaning) without Performance's min_perf 100 % idle waste. To be tested.
Addendum §42 (25 Dec ~22:15, read-only):
- Charger: USB-C PD 20 V × 5 A = **100 W**; the battery was charging at ~39 W (65–76 %) during the test. So in Turbo: 48 W CPU + ~10–12 W rest + ~40 W charging ≈ 100 W. **Hypothesis: the Turbo cap may be the charger budget.** No charge-limit interface exists (`BAT0` has no charge_control_*), so re-test Turbo with the battery full.
- Core limits (MSRs): all 16 CPUs online, no Linux caps (scaling_max = each type's max; only Power saver removes turbo). HWP highest/guaranteed perf: P-cores 82/32 (5.1 / 2.0 GHz), E-cores 62/21 (base 1.4 GHz, Intel spec max 4.4 GHz), LP-E 25/7 (2.5 / 0.7 GHz). Turbo ratio limits (P): 1–4 cores active → 5.1 GHz, 5–8 active → 4.8 GHz. TjMax 105 °C, TCC offset 15 → thermal throttle at **90 °C** (tests peaked at 77–80 °C). In Turbo all-core, P-cores ran 4.0 GHz: below the 4.8 GHz allowed, because of the power cap.

## 43. Power-mode design notes (25 Dec ~22:25)
- User idea: make **Power saver the daily driver** (work is mostly SSH + office tasks). Design accordingly: Power saver = turbo kept but lazy (EPP power) + Slimbook Silent; Balanced / Performance / Ultra above it.
- Fedora's Power saver also sets **Wi-Fi power saving to the maximum level** (`tuned` powersave script → `enable_wifi_powersave` = level 5; `iw … get power_save` = on). Measured now, in Power saver, ping to the router over Wi-Fi: 1 s interval avg 10.9 ms (10.4–11.5); 0.2 s interval avg 12.4 ms, max 40 ms. That's extra latency on every SSH keystroke, against the user's "no network latency" rule. Baseline with power saving off: not measured yet (needs a toggle). USB autosuspend is **not** enabled by it (`USB_AUTOSUSPEND` unset), so the mouse receiver isn't affected.
- Idle power barely depends on the mode: the §40 awake-idle test (2.5 W, PC10 59 %) was in Power saver; Balanced idle was similar (§16). Modes matter for bursts and sustained load.
- **User requirement (25 Dec ~22:30): no idle waste in Performance or Ultra.** → No min_perf 100 % in either; Ultra won't force fans to max (that wastes power and makes noise at idle); let the Turbo fan curve or a load-triggered rule handle it; the raised power cap only acts under load. Tests must show idle and video power in Performance/Ultra ≈ Balanced/Power saver.

## 44. Power-mode tuning on the charger (25 Dec 22:39–23:12; `scripts/modes_test_ac.sh`, log `tests/modes_test_ac.txt`)
All under tuned powersave (so **EPB 15**) unless noted; bursts = 6 × 1 s one-core openssl (2 s gaps); "MB/J" = burst work per package energy.
| Candidate | bursts MB/s | MB/J | one core 15 s | all cores | all-core W |
|---|---|---|---|---|---|
| A today's Power saver (turbo off, EPP 255) | 1831 | 302 | 1838 (1.97 GHz) | 22 472 | 16.6 |
| B turbo on, EPP 255 | 2093 | 319 | 2114 (2.04 GHz) | 26 146 | 19.4 |
| **C turbo on, EPP 192** | **4168** | 308 | 3634 (3.46 GHz) | 26 446 | 20.5 |
| D EPP 128, Silent | 4033 | 304 | 4392 (4.68 GHz) | 40 698 | 32.4 |
| E EPP 64, Silent | 4567 | 267 | 4680 | 40 557 | 32.8 |
| F EPP 0, Silent | 4537 | 263 | 4477 | 40 153 | 32.6 |
| G EPP 0, Normal | 4671 | 244 | 4646 | 45 427 | 43.1 |
| H EPP 0, Turbo | 4686 | 252 | 4667 | 47 616 | 48.1 |
- **EPP 192 (C) gives 2.3× the burst speed of today's Power saver at the same energy per unit of work** (308 vs 302 MB/J); sustained all-core only +4 W (20.5 vs 16.6 W). EPP 255 + turbo (B) is ≈ turbo off. EPP ≤ 64 costs ~13 % efficiency for ~10 % more speed.
- **Slimbook custom power limit doesn't work on this EC** (EC 1.20): writing `custom_tdp` (55/65/120, 65/80/120, 80/90/120) gives no error but reads back "0 0 0", `custom_mode` stays 0, and U1–U3 behave exactly like plain Turbo (48 W). → **Ultra can't exceed Turbo's ~48 W** through the EC.
- **Charger-budget hypothesis rejected:** in Turbo the battery was charging only +11.5 W (95 %), so the total was ≈ 48 + 11.5 + ~10 ≈ 70 W, well under 100 W, and the CPU still stopped at 48 W. 48 W is Slimbook's Turbo limit.
- **EPB is the hidden culprit behind the slow Balanced** (`balcheck`/`epbsweep`, in Fedora Balanced, EPP 128, Silent): EPB 0 / 4 / 6 → one core 2551 / 2585 / 2620 MB/s, all-core ~26 000 MB/s at 17–19 W; **EPB 7 / 8 / 10 / 15 → one core 4365–4540, all-core ~40 800 at 29–30 W**. Fedora's Balanced sets EPB "normal" = 6, which on this Arrow Lake + Slimbook combination caps performance hard (sharp threshold between 6 and 7). With EPP 0 (Fedora Performance) EPB 0 doesn't hurt. Mechanism unknown (firmware/PCode interpretation of EPB as a platform slider?); DTT device 00:04.0 present (workload_hint enabled, type 3; power_floor off; its power limits 90 W). → Our profiles must set **EPB ≥ 8** explicitly. Idle cost of EPB 15 vs 6 to be checked on battery.

## 45. Power-mode tuning on battery (25 Dec 23:19–23:32, 100→~97 %; `scripts/modes_test_bat.sh idle|load`, log `tests/modes_test_bat.txt`)
Idle = 20 s screen off, hands off (laptop W from the battery). The "light" load turned out too light (≈ idle), so it's ignored.
| Candidate | idle laptop W | idle package W / PC10 | bursts MB/s | all cores MB/s | all-core package / laptop W |
|---|---|---|---|---|---|
| A today's Power saver (turbo off, Wi-Fi PS on) | **3.2** | 2.65 / 44 % | 1830 | 22 691 | 15 / 23.5 |
| D6 today's Balanced (EPP 128, EPB 6, Silent) | 3.8 | 2.70 / 44 % | 3846 | 25 863 | 17 / 25.6 |
| **C new Power saver (EPP 192, EPB 15, Silent)** | **3.4** | 2.75 / 46 % | 3382 | 25 892 | 17 / 25.9 |
| **N new Balanced (EPP 128, EPB 15, Normal)** | **3.4** | 2.70 / 42 % | 4035 | **47 110** | **39 / 51.8** |
| F EPP 0, Silent | **5.1** | 3.81 / 52 % | — | — | — |
| T EPP 0, Turbo | **5.3** | 3.93 / 52 % | 4684 | 46 563 | 39 / 52.6 |
| Wi-Fi power saving on / off (EPP 192) | 3.7 / 3.7 | 2.64 / 2.71 | ping router avg 9.6 ms (max 13.8) / 7.5 ms (max 52, one outlier) | | |
Findings:
- **EPP 0 = idle waste even without min_perf 100 %**: +1.7–1.9 W laptop at idle (package 3.8–3.9 vs 2.7 W) → Performance must not use EPP 0 (candidate EPP 64: same speed as EPP 0 in §44; idle cost to check).
- **Slimbook Turbo/Normal don't add idle power** (T ≈ F; N ≈ C).
- **On battery, Normal and Turbo allow ~39 W package (≈ 52 W laptop)**: all-core 47 000 MB/s, about AC-Turbo level. The earlier "~20 W on battery" (§25) came from Silent + Balanced's EPB 6, not from a battery limit.
- New Power saver (C) idle ≈ today's (3.4 vs 3.2 W, within noise) with ~1.8–2.3× faster bursts.
- **Wi-Fi power saving: no measurable battery saving** (3.7 vs 3.7 W), ~2 ms more average latency → turn it off in every mode.

## 46. Final checks and installed power modes (25 Dec 23:36–23:50; `scripts/modes_final_check.sh`, log `tests/modes_final_check.txt`)
- Idle on battery, screen off, Slimbook Turbo, EPB 15: **EPP 64 → laptop 2.9 W** (package 2.49), **EPP 32 → 2.8 W** (2.43), **EPP 0 → 4.1 W** (3.36). The idle waste is only at EPP 0; EPP 64 has full single-core speed (§44: 4680 MB/s) → Performance uses 64.
- Linux RAPL limit (both MSR and MMIO, PL1 = PL2) is obeyed under the Slimbook modes: **Normal + 35 W → exactly 35 W package**, all-core 44 752 MB/s, laptop 45.5 W from battery. Silent + 20 W → 17 W (Silent's own battery cap is lower). User's plan: Power saver 20 W, Balanced 35 W, Performance 48 W (= Turbo, no extra limit).
- No "Ultra": the EC ignores `custom_tdp` (§44), so Turbo is the ceiling; agreed with the user.
- **Installed** (tuned 2.29 profiles, all `governor=powersave` (intel_pstate active), `boost=1`, `energy_perf_bias=15`, `kernel.nmi_watchdog=0`, `[audio] timeout=10`; no min_perf, no fan forcing):
  - `ps-powersave`: EPP 192, Slimbook 1 (Silent), RAPL 20/20 W, `vm.dirty_writeback_centisecs=1500`.
  - `ps-balanced`: EPP 128, Slimbook 2 (Normal), RAPL 35/35 W.
  - `ps-performance`: EPP 64, Slimbook 3 (Turbo), RAPL 90/90 W (the BIOS value, i.e. no extra limit).
  - `/etc/tuned/ppd.conf`: default power-saver; the same three profiles on charger and battery. NetworkManager `wifi.powersave=2` (off).
  - Verified by switching through the D-Bus API (same as the battery-icon menu): each mode set EPP/EPB/turbo/Slimbook mode/RAPL (MSR + MMIO)/sysctls as listed; no tuned warnings; boot cmdline untouched (`TUNED_BOOT_CMDLINE=` empty). Wi-Fi PS set off live with `iw` (no reconnect).
  - The modes are global (every boot entry), unlike the sleep fixes. Undo: `uninstall.sh` restores Fedora's `ppd.conf` and removes the profiles + NM file.
- To check later: (1) after the next restart, that the Slimbook mode is applied at boot (the qc71 module must be loaded before tuned starts); (2) after a sleep, that the RAPL limit and Slimbook mode survive the wake (firmware may reset them); if not, re-apply the mode from `powershock-sleep.service`.

## 47. Moved into the deepidle repo, installer for other machines (26 Dec)
- Findings and fixes moved out of powershock (which stays the measurement tool) into this repo; the hand-made install became `payload/` + a `curl | bash` installer that detects per fix whether the machine matches tested hardware (`lib/install-root.sh`). Names `powershock-*`/`ps-*` → `deepidle-*`; boot flag `powershock=on` → `deepidle=on`. deepidle is independent of powershock: its code has no knowledge of the first install, which was removed by hand on this laptop before installing deepidle.
- **Latent bug found in the first install:** its kernel-install plugin was `95-powershock-entry.install`. Fedora's `/usr/lib/kernel/install.d/95-set-boot-entry.install` runs after it (alphabetical order) and, with `UPDATEDEFAULT=yes` in `/etc/sysconfig/kernel`, sets `saved_entry` to the new kernel's normal entry (`tmp_saved_entry` from `20-grub.install`). So on the first kernel update the "· power fixes" entry would have been repointed but **no longer the default**. Fixed by naming the plugin `99-deepidle-entry.install` (runs after it; `99-grub-mkconfig` doesn't touch `saved_entry`).
- The ACPI fix no longer ships the vendor table: `acpi/slimbook-executive-14-uc2/make-ssdt16-v3.py` rebuilds v3 from the machine's own table (6 byte edits + checksum, refuses any other input); output verified identical to the tested v3 from the saved original, the saved v3 and the live table.
- Performance profile: no fixed 90 W RAPL value any more (it would lower other laptops' limits); tuned restores the firmware value when leaving the capped modes.

## 48. After the switch to deepidle (26 Dec 00:25–00:45)
- Restart into "Fedora 45 (Linux 7.3.10) · power fixes" (`deepidle=on`): table override loaded, corrected table active, HPET counter stopped (config 0x0), NVMe LTR ignored (index 41), all units OK, Wi-Fi PS off, Power saver applied (EPP 192, EPB 15, Silent).
- Charger unplugged: `deepidle-ethernet auto` removed the chip, port D3cold.
- **Open issue: Power saver's long-term limit (PL1) was 90 W after boot** while PL2 was 20 W as set (MSR and MMIO alike). tuned applied the profile at 7.97 s; something reset PL1 only, within the first ~2 min. Re-applying the profile holds 20/20 W (watched 20 s, and through a charger unplug), so charger events are not the cause. Effect: in Power saver, long heavy loads can reach Silent's own ~32 W cap instead of 20 W; idle and bursts unaffected. Next: log PL1 every second during the next boot to find the moment, then re-apply after it (e.g. a oneshot ordered after the culprit).
- The manual Ethernet switch moved out of deepidle (the user's desktop project provides its own); deepidle keeps the automatic charger/sleep switching and `sudo deepidle-ethernet on|off`.
- The temporary passwordless sudo used during the investigation was removed.
