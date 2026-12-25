# Diagnostic Checks Log (2026-12-23)

Read-only hardware diagnostics run after the calibration (`quick_cal`, `full_cal`) and 3×30-min baseline YouTube runs (`30%`, `65%`, `100%`), before making any system configuration changes.

---

## Check #1 — `pmc_core` Hardware Sleep Blockers (LTR, Substates, PCH IP Power Gating)

### Key Findings
- **`PMC1:SOUTHPORT_E` (Kingston NV3 NVMe SSD `01:00.0` on IOE tile):**
  - Reporting **`LTR = 4,096 ns` (4.1 µs)** → propagates to `PMC0:IOE_PMC = 6,144 ns` (6.1 µs).
  - `PMC1:SPE_D3_STS = 0`, `PMC1:SPE_PGD0_PG_STS = 0` (awake, not sleeping).
  - **Impact:** A 4.1 µs latency budget makes `PC3`, `PC6`, `PC8`, and `PC10` impossible.
- **`PMC0:SOUTHPORT_B` (Motorcomm YT6801 Ethernet `2c:00.0` + Genesys SD Card Reader `2d:00.0` on SoC tile):**
  - Reporting **`LTR = 66,560 ns` (66.6 µs)** — also too short for `PC8`/`PC10`.
  - `PMC0:SPB_D3_STS = 0`, `PMC0:SPB_PGD0_PG_STS = 0`, `PMC0:PCIE_DEEP_PM_REQ_STS = 0`.
  - Combined with `snapshot_start.json`'s `lspci -vv`, `2c:00.0` ↔ `00:1c.0` is the **only** PCIe link with `ASPM Disabled` and `L1.1-/L1.2-`.
- **All other unused ports (`SPA`, `SPC`, `SPD`, `XHCI`, `SATA`, `LPSS`, `HD_AUDIO`):** cleanly asleep (`1` / `Off`).

### Raw Output (Key Excerpts)
```text
=== PMC FILES ===
die_c6_us_show  ltr_ignore   ltr_show             pch_ip_power_gating_status  substate_live_status_registers  substate_residencies
lpm_latch_mode  ltr_restore  package_cstate_show  slp_s0_residency_usec       substate_requirements           substate_status_registers

=== LTR SHOW (non-zero entries) ===
1   PMC0:SOUTHPORT_B  LTR: RAW: 0x88418841  Non-Snoop(ns): 66560  Snoop(ns): 66560  LTR_IGNORE: 0
25  PMC0:IOE_PMC      LTR: RAW: 0x84c084c0  Non-Snoop(ns): 6144   Snoop(ns): 6144   LTR_IGNORE: 0
41  PMC1:SOUTHPORT_E  LTR: RAW: 0x84808480  Non-Snoop(ns): 4096   Snoop(ns): 4096   LTR_IGNORE: 0

=== SUBSTATE LIVE STATUS (key flags) ===
PMC0:SPB_PGD0_PG_STS        0   (SPA=1, SPC=1, SPD=1)
PMC0:SPB_D3_STS             0   (SPA=1, SPC=1, SPD=1)
PMC0:CNVI_D3_STS            0   (Wi-Fi connected)
PMC0:PCIE_DEEP_PM_REQ_STS   0
PMC0:CPU_C10_REQ_STS        0
PMC1:SPE_PGD0_PG_STS        0   (SPA=1, SPB=1, SPC=1, SPD=1, SPF=1)
PMC1:SPE_D3_STS             0
PMC1:PCIE_DEEP_PM_REQ_STS   1
PMC1:CPU_C10_REQ_STS        0
```

---

## Check #2 — Display `PSR2` (Panel Self Refresh 2) on a Static Desktop

### Key Findings
- **PASS / COMPLETELY HEALTHY:** On an untouched static desktop, `PSR2` + `PSR2 selective fetch` are enabled and the display link is in **`DEEP_SLEEP`** (`Busy frontbuffer bits: 0x00000000`).
- **Not a leak / not blocking `PC8`/`PC10`:** No display PSR changes needed.
- *(Tooling note: On kernel 7.3 / Arrow Lake, the status line is named `Source PSR/PanelReplay status` and `Performance counter` stays `0` under PSR2 deep sleep — explains why `powermon.py` logged `0.0%`.)*

### Raw Output
```text
=== PSR BEFORE ===
Sink support: PSR = yes [0x03], Panel Replay = no, Panel Replay Selective Update = no, Panel Replay DSC support = not supported
PSR mode: PSR2 enabled
Source PSR/PanelReplay ctl: enabled [0x80004b26]
Source PSR/PanelReplay status: DEEP_SLEEP [0x80000100]
Busy frontbuffer bits: 0x00000000
Performance counter: 0
PSR2 selective fetch: enabled

=== PSR AFTER 10s STILL ===
Sink support: PSR = yes [0x03], Panel Replay = no, Panel Replay Selective Update = no, Panel Replay DSC support = not supported
PSR mode: PSR2 enabled
Source PSR/PanelReplay ctl: enabled [0x80004b26]
Source PSR/PanelReplay status: DEEP_SLEEP [0x80000100]
Busy frontbuffer bits: 0x00000000
Performance counter: 0
PSR2 selective fetch: enabled
```

---

## Check #3 — SSD (`NVMe`), Ethernet (`2c:00.0`), and SD Card Reader (`2d:00.0`) Sleep Capabilities

### Key Findings
1. **Kingston NV3 SSD (`01:00.0`, `KINGSTON SNV3S500G`, `SM2268XT2`, fw `SDU00103`) — Why `SOUTHPORT_E` stays at `LTR = 4,096 ns`:**
   - Supports 5 NVMe power states (`PS0`–`PS4`):
     - `PS0–PS2`: operational (`5.0 W / 4.0 W / 3.0 W`)
     - `PS3`: non-operational (`0.30 W`, `enlat=10 ms`, `exlat=50 ms` → `60 ms` combined)
     - `PS4`: non-operational (`0.30 W`, `enlat=50 ms`, `exlat=100 ms` → **`150 ms` combined**)
   - **Smoking gun:** Linux's default `nvme_core.default_ps_max_latency_us` is **`100,000 µs` (`100 ms`)**, so Linux's APST table (`get-feature 0x0c`) ONLY configured `PS0/1/2 → PS3` after `2000 ms` and **completely excluded `PS4`** (`Entry[3]` = `0 ms → PS0`)!
   - Even though `ASPM L1 + L1.1 + L1.2` is enabled on `01:00.0` (`LTR1.2_Threshold = 116,736 ns`), `PS3` still holds `LTR = 4,096 ns` (far below `116,736 ns`), preventing L1.2 entry and vetoing Intel `PC3–PC10`.
   - Also note `/sys/class/nvme/nvme0/quirks: simple_suspend` and `device/power/control: on` (HMB = 64 MiB: `16384 × 4 KiB`).
2. **Motorcomm YT6801 Ethernet (`2c:00.0`) — Hardware supports event-driven D3 wake, currently disabled:**
   - Hardware explicitly supports **`PME(D0+, D1+, D3hot+, D3cold+)`** (event-driven wake from deep D3 sleep on cable plug-in) AND **`ASPM L1 + L1.1 + L1.2`** (`LTR1.2_Threshold = 116,736 ns`).
   - Currently stuck in **`D0`** with **`PME-Enable-`**, **`ASPM Disabled`**, and **`L1.1- / L1.2-`**.
3. **Genesys Logic GL9767 SD Card Reader (`2d:00.0`) — Hardware supports event-driven D3 wake, currently stuck in D0:**
   - Hardware explicitly supports **`PME(D1+, D2+, D3hot+, D3cold+)`** and ALREADY has `ASPM L1 + L1.1 + L1.2 Enabled`.
   - Currently stuck in **`D0`** with **`PME-Enable-`** because `power/control=on` (and root port `00:1c.5` also has `power/control=on`).

### Raw Output (Key Excerpts)
```text
=== NVME QUIRKS & MODEL ===
/sys/class/nvme/nvme0/model:KINGSTON SNV3S500G
/sys/class/nvme/nvme0/firmware_rev:SDU00103
/sys/class/nvme/nvme0/quirks:simple_suspend
/sys/class/nvme/nvme0/power/control:auto
/sys/class/nvme/nvme0/device/power/control:on

=== NVME POWER STATES (PS0..PS4) ===
npss      : 4
apsta     : 0x1
hmpre     : 16384
hmmin     : 16384
hmminds   : 64
ps      0 : mp:5.0000W operational enlat:100 exlat:100 rrt:0 rrl:0
ps      1 : mp:4.0000W operational enlat:200 exlat:200 rrt:1 rrl:1
ps      2 : mp:3.0000W operational enlat:400 exlat:400 rrt:2 rrl:2
ps      3 : mp:0.3000W non-operational enlat:10000 exlat:50000 rrt:3 rrl:3
ps      4 : mp:0.3000W non-operational enlat:50000 exlat:100000 rrt:4 rrl:4

=== NVME CURRENT POWER STATE & APST ===
Power State (PS): 0
APSTE: Enabled
Entry[0..2]: ITPT=2000 ms -> ITPS=3
Entry[3..31]: ITPT=0 ms -> ITPS=0   (PS4 excluded!)

=== PCIe PM & LTR CAPABILITIES ===
01:00.0 (Kingston NV3): Status: D0 PME-Enable- | LnkCtl: ASPM L1 Enabled | L1SubCtl1: PCI-PM_L1.2+ ASPM_L1.2+ LTR1.2_Threshold=116736ns
2c:00.0 (Motorcomm YT6801): Flags: PME(D0+,D1+,D3hot+,D3cold+) | Status: D0 PME-Enable- | LnkCtl: ASPM Disabled | L1SubCtl1: PCI-PM_L1.2- ASPM_L1.2- LTR1.2_Threshold=116736ns
2d:00.0 (Genesys GL9767 SD): Flags: PME(D1+,D2+,D3hot+,D3cold+) | Status: D0 PME-Enable- | LnkCtl: ASPM L1 Enabled | L1SubCtl1: PCI-PM_L1.2+ ASPM_L1.2+ LTR1.2_Threshold=116736ns
```

---

## Check #4 — Keyboard Backlight (`ff`?) & Slimbook EC (`qc71_laptop`) Fan / Power State

### Key Findings
- **Keyboard backlight — CLEARED:** Visually OFF during all benchmarks. `slimbookctl` returning `ff` (`Failed to retrieve keyboard backlight:2`) is just an unsupported/sentinel read on Executive-14-UC2, not a real LED drain.
- **EC (`qc71_laptop`) & Fan 1:**
  - `performance_mode = 2` (Balanced), `silent_mode = 0`, `custom_mode = 0`, RAPL `package-0` limits `90 W / 90 W`.
  - `fan1_input = 1844 RPM` (`pwm1 = 63/255` ≈ 25% duty cycle, `pwm1_enable = 2` auto) at just **`43 °C`**.
  - Likely spinning simply because the continuous `3.5 W` SoC leak holds idle/video temperature right above the EC's ~42 °C fan-on threshold. Fixing the SoC leak first may drop fan duty cycle to ~0% naturally with zero EC/TDP throttling needed.

### Raw Output
```text
=== KEYBOARD BACKLIGHT ===
Failed to retrieve keyboard backlight:2
ff
ff
(leds: capslock, numlock, scrolllock, phy0-led)

=== EC (qc71_laptop) & FANS ===
performance_mode:2 | silent_mode:0 | turbo_mode:0 | custom_mode:0
fan1_input:1844 | fan2_input:0 | temp1_input:43000 (43.0 C)
pwm1:63 | pwm1_enable:2 | pwm2:63

=== RAPL LIMITS ===
intel-rapl:0 (package-0): c0=90000000uW c1=90000000uW
```

---

## Check #5 — `IRQ 35` (`I2C` Touchpad) & Intel Wi-Fi (`00:14.3` `CNVi`)

### Key Findings
- **`IRQ 35` (`i2c_designware.1`) — CLEARED:** Connected to `i2c-UNIW0001:00` (the built-in Uniwill/Tongfang touchpad). Fired **0 interrupts** over 3 seconds while untouched (`2606217 → 2606217`). Not a leak.
- **Intel Arrow Lake `CNVi` Wi-Fi (`00:14.3`) — CLEARED:** `iw` confirms `Power save: on`, and Check #1 showed `PMC0:CNV LTR = 0` (not blocking `PC3–PC10`). PCI `power/control=on` is normal while associated with an access point. Leave untouched to preserve zero-latency networking.

### Raw Output
```text
=== I2C ===
i2c-UNIW0001:00 -> 0000:00:15.3/i2c_designware.1/i2c-1/i2c-UNIW0001:00 (touchpad)
IRQ 35 before (3s untouched): 2606217 (cpu1), 29204 (cpu8)
IRQ 35 after  (3s untouched): 2606217 (cpu1), 29204 (cpu8)  -> 0 IRQs/s

=== WIFI (00:14.3) ===
00:14.3 Network controller: Intel Corporation Arrow Lake CNVi WiFi
Flags: PME(D0+,D1-,D2-,D3hot+,D3cold+) | Status: D0 PME-Enable-
Power save: on
/sys/bus/pci/devices/0000:00:14.3/power/control: on
/sys/bus/pci/devices/0000:00:14.3/power/runtime_status: active
```

---

## Check #6 — Video Hardware Decode (`VA-API` Codecs)

### Key Findings
- Confirmed from earlier `vainfo` (`/usr/lib64/dri/iHD_drv_video.so`, `libva-intel-media-driver-26.3.5` Fedora free build) + 3×30-min YouTube runs:
  - **Supported in HW:** `VP8`, `VP9` (Profiles 0–3), `AV1` (Profile 0), `MPEG2`, `JPEG`.
  - **Missing in Fedora free build:** `H.264` and `HEVC` (would only matter for non-YouTube H.264/HEVC streams like Twitch or Zoom web).
  - **YouTube playback verified:** Firefox uses hardware decode on `gt1` (`gt1 RC6 = 96.8–96.9%`, CPU total only `2.0–2.3%`, `CorWatt = 1.12–1.18 W`, `GFXWatt = 0.36–0.43 W`).

---

## Complete Diagnostic Verdict (Before Any Tuning)

### Measured Baseline Summary (`balanced-battery`, 60 Hz, zero external devices)
- **Idle (`30%` brightness, `full_cal`):** **`9.11 W`** (`~10.9 h`) = `0.76 W` CPU cores + `0.00 W` iGPU + **`3.51 W` SoC/Uncore** + **`4.88 W` Rest-of-System**.
- **YouTube 1080p60 (`30%` / `65%` / `100%`, bias-corrected −57 mW):** **`12.20 W`** (`8.12 h`) / **`13.25 W`** (`7.48 h`) / **`14.64 W`** (`6.77 h`).
- **Display backlight curve:** **`~3.4–3.5 W`** total 0%→100% swing (`+1.10 W` from 30%→65%, `+1.31 W` from 65%→100%) — efficient, not the main leak.
- **0%-backlight YouTube floor:** **`~11.15 W`** (`~5.4 W` Intel Package + `~5.8 W` Rest-of-System).
- **Package C-states since boot (`pmc_core`):** `PC2` only — **`PC3 = PC6 = PC7 = PC8 = PC9 = PC10 = 0`**.

### Cleared Subsystems (Already Healthy — Leave Alone)
- Display `PSR2` (`DEEP_SLEEP` on static screen, `psr2_sel_fetch: enabled`)
- Idle CPU cores (`0.75 W`, `98.9%` `C3ACPI`) & idle iGPU (`gt0 99.95%`, `gt1 100%` RC6, `0.00 W`)
- YouTube hardware `VA-API` decode on `gt1`
- USB hubs/webcam, Thunderbolt, NPU, Bluetooth (off), Audio at idle
- Intel `CNVi` Wi-Fi (`Power save: on`, `PMC0:CNV LTR = 0`)
- Touchpad `I2C` (`UNIW0001:00`, `0 IRQ/s` untouched)
- Keyboard backlight (visually OFF; `ff` is an unsupported `slimbookctl` read)

### The Exact Two Hardware Culprits Blocking `PC3–PC10` (To Test 1-by-1, Reversibly)
1. **Culprit A — `PMC0:SOUTHPORT_B` (Unplugged Ethernet `2c:00.0` + SD Card Reader `2d:00.0`):**
   - Both chips explicitly support hardware wake-on-plug (`PME D3hot+/D3cold+`), yet both are stuck in `D0` (`power/control=on`, `PME-Enable-`).
   - Motorcomm YT6801 Ethernet (`2c:00.0` ↔ `00:1c.0`) is also the **only** PCIe link on the motherboard with `ASPM Disabled` and `L1.1-/L1.2-` despite hardware support.
   - Effect: holds `PMC0:SOUTHPORT_B LTR = 66,560 ns` and `PMC0:PCIE_DEEP_PM_REQ_STS = 0`.
2. **Culprit B — `PMC1:SOUTHPORT_E` (Kingston NV3 NVMe SSD `01:00.0`, `SM2268XT2`):**
   - Linux's default `100 ms` APST cutoff (`default_ps_max_latency_us = 100000`) excludes `PS4` (`enlat=50 ms + exlat=100 ms = 150 ms`), capping APST at `PS3`.
   - In `PS3`, the SSD still advertises `LTR = 4,096 ns` (far below the `116,736 ns` `L1.2` threshold), holding `PMC1:SOUTHPORT_E = 4,096 ns` (`PMC0:IOE_PMC = 6,144 ns`) and making `PC3–PC10` impossible.
3. **Likely Downstream Side-Effect (Verify After Fixing A + B):**
   - Primary fan spinning 77–92% of the time at `43–45 °C` under `EC=2` (Balanced) is likely triggered by the continuous `3.5 W` SoC leak keeping chassis temperature right above the fan-on threshold.

---

## Check #7 (Test 1) — BIOS C-State Limit, `/dev/cpu_dma_latency`, PCIe LTR Ceilings & `pmc_core/substate_requirements`

- **Conditions:** Plugged into AC (charging), read-only check (`no_turbo=0`, `governor=powersave`, `EPB=6`).

### Key Findings
1. **BIOS Package C-State Limit is UNLIMITED — CLEARED:**
   - `MSR_PKG_CST_CONFIG_CONTROL: 0x74008008 (..., locked, pkg-cstate-limit=8 (unlimited))` — the BIOS did **not** cap the CPU package to `PC2`.
   - *(Note to watch: `MSR_PKGC3/6/8/10_IRTL` all read `0x00000000 (NOTvalid, 0 ns)`; Test 2 will show whether Arrow Lake-H simply ignores these legacy MSRs or if firmware left them uninitialized.)*
2. **`/dev/cpu_dma_latency = 2000000000 µs` (default) — CLEARED:**
   - No Linux daemon or process is holding a PM QoS latency lock blocking deep C-states.
3. **BIOS PCIe LTR Ceilings — CLEARED (all three are generous `15.7 ms`):**
   - `01:00.0` (Kingston NV3 NVMe): `Max snoop / no-snoop latency = 15,728,640 ns` (`~15.7 ms`)
   - `2c:00.0` (Motorcomm YT6801 Ethernet): `Max snoop / no-snoop latency = 15,728,640 ns` (`~15.7 ms`)
   - `2d:00.0` (Genesys GL9767 SD): `Max snoop / no-snoop latency = 15,728,640 ns` (`~15.7 ms`)
   - Confirms the BIOS is **not** forcing tiny LTR limits; the `4,096 ns` and `66,560 ns` values come from the devices/drivers themselves.
4. **`SMI = 0` without `powermon` running:**
   - Over the 2 s `turbostat` window (without `powermon`), `SMI = 0` (compared with `16.1` ≈ 1 SMI per 2 s during every baseline run). Strong evidence that the old 2 s EC/ACPI/SMBus polling in `powermon` was causing ~1 SMI per sample (to be verified cleanly in `--mode observer`).
5. **`pmc_core/substate_requirements` confirms the exact peripheral checklist:**
   - The only two active peripheral PCIe ports marked `Required` for `S0i2.0/1/2` whose `Live Status` is NOT ready are **`pmc0: SPB_PGD0_PG_STS`** (`SOUTHPORT_B`: Ethernet + SD) and **`pmc1: SPE_PGD0_PG_STS`** (`SOUTHPORT_E`: NVMe). Unused ports (`SPA`, `SPC`, `SPD`, `SPF`, `XHCI`, `XDCI`, `SATA`, `GNA`, `THC0/1`, `CSE`) all read `Yes`. (`LPSS` was active only at that instant from keyboard/touchpad input; Check #1 showed it sleeps when untouched.)
   - Also noted: `SysWatt = 4.96 W` on AC (vs. constant `0.38 W` on battery).

### Raw Output (Key Excerpts)
```text
cpu0: MSR_PKG_CST_CONFIG_CONTROL: 0x74008008 (UNdemote-C1, demote-C1, locked, pkg-cstate-limit=8 (unlimited))
/dev/cpu_dma_latency: 2000000000 usec (default)
current_driver: intel_idle | current_governor: menu
cpu0: C1ACPI (MWAIT 0x0) | C2ACPI (MWAIT 0x21) | C3ACPI (MWAIT 0x60)
cpu0: MSR_PKGC3_IRTL:  0x00000000 (NOTvalid, 0 ns)
cpu0: MSR_PKGC6_IRTL:  0x00000000 (NOTvalid, 0 ns)
cpu0: MSR_PKGC8_IRTL:  0x00000000 (NOTvalid, 0 ns)
cpu0: MSR_PKGC10_IRTL: 0x00000000 (NOTvalid, 0 ns)
Uncore Frequency package0 die0: 400 - 3900 MHz (1500 MHz)
SMI=0 | Pkg%pc2=38.28% | Pkg%pc3=pc6=pc8=pc10=0.00% | PkgWatt=4.38W | CorWatt=0.87W | GFXWatt=0.06W | SysWatt=4.96W

LTR Ceilings (lspci -vvv):
01:00.0 / 2c:00.0 / 2d:00.0 -> Max snoop latency: 15728640ns | Max no snoop latency: 15728640ns

pmc_core/substate_requirements (notable Required & Live Status != Yes):
pmc0: SPB_PGD0_PG_STS | Required (S0i2.0/1/2) | Live Status: [blank]
pmc1: SPE_PGD0_PG_STS | Required (S0i2.0/1/2) | Live Status: [blank]
(All other unused IP blocks SPA, SPC, SPD, SPF, XHCI, XDCI, SATA, GNA, CSE, THC0/1 = Yes)
```

---

## Check #8 (Test 2A) — Baseline `s2idle` Sleep Diagnostic (`warn_on_s0ix_failures=Y`)

- **Conditions:** Untouched hardware defaults, `rtcwake -m freeze` (user woke manually after ~12 s: `21:20:54 → 21:21:06`), `warn_on_s0ix_failures` reset back to `N`.

### Key Findings
- **100% conclusive — stuck at `PC2` even during full `s2idle` suspend:**
  - `Package C2` increased by **`11.67 seconds`** (`11,825,286,016 → 11,836,955,097 µs`) out of the 12 s sleep.
  - **`Package C3 = C6 = C7 = C8 = C9 = C10 = 0`**, `last_hw_sleep = 0`, `slp_s0_residency_usec = 0`, `low_power_idle_{cpu,system}_residency_us = 0`, all `pmc0/pmc1 S0i2.0/1/2 = 0`.
  - Exact kernel PMC message: **`intel_pmc_core INT33A1:00: CPU did not enter Package C10!!! (Package C10 cnt=0x0)`**.
- **What this proves:** Even with all apps frozen, display/GPU/Wi-Fi/NVMe suspended, and `ltr_ignore_all_suspend=Y` ignoring device LTRs, the Intel SoC cannot cross from `PC2` into `PC3–PC10`. That points squarely at an active PCIe link/clock blocker (leading suspect: `dwmac-motorcomm` Ethernet `2c:00.0` disabling `ASPM` & `PCI-PM L1/L1.1/L1.2`).
- *(Confirmed cosmetic resume error: `spd5118 16-0050 / 16-0052: spd5118_resume returns -6`.)*

### Raw Output (Key Excerpts)
```text
BEFORE: Package C2: 11825286016 | C3..C10: 0 | last_hw_sleep: 0 | slp_s0_residency_usec: 0
AFTER : Package C2: 11836955097 | C3..C10: 0 | last_hw_sleep: 0 | slp_s0_residency_usec: 0
SUBSTATE RESIDENCIES: pmc0 S0i2.0/1/2 = 0 | pmc1 S0i2.0/1/2 = 0

21:20:54 PM: suspend entry (s2idle)
21:21:06 PM: suspend devices took 0.366 seconds
21:21:06 intel_pmc_core INT33A1:00: CPU did not enter Package C10!!! (Package C10 cnt=0x0)
21:21:06 intel_pmc_core INT33A1:00: Prev Package C2 cnt = 0x27a5c3251040, Current Package C2 cnt = 0x27afb61d2e60
21:21:06 intel_pmc_core INT33A1:00: Prev Package C3..C10 cnt = 0x0, Current = 0x0
21:21:06 PM: suspend exit
```

---

## Check #9 (Test 2B) — Live Ethernet `ASPM` & `PCI-PM L1 / L1.1 / L1.2` Re-Enable + 15 s `s2idle` Test (Unplugged)

- **Conditions:** Unplugged on battery (`96%`, `AC0=0`, `USBC000:001=0`, `USBC000:002=0`), live per-device sysfs write on `0000:2c:00.0` (`dwmac-motorcomm`), auto-reverted cleanly at end of test.

### Key Findings
1. **Ethernet `L1 / L1.1 / L1.2` (`ASPM` + `PCI-PM`) enabled cleanly via sysfs:**
   - All 5 flags flipped `0 → 1` and `lspci -vv -s 2c:00.0` confirmed `LnkCtl: ASPM L1 Enabled` and `L1SubCtl1: PCI-PM_L1.2+ PCI-PM_L1.1+ ASPM_L1.2+ ASPM_L1.1+`.
   - Proves the BIOS originally left L1/L1.2 enabled before `dwmac-motorcomm` disabled it at probe.
2. **Yet BOTH awake AND 15 s unplugged `s2idle` STILL remained stuck at `PC2` (`PC3..PC10 = 0`):**
   - Awake (6 s): `Pkg%pc2 = 30–35%`, `PC3 = PC6 = PC8 = PC10 = 0.00%`, `SMI = 0`, `SOUTHPORT_B = 66,560 ns`, `SOUTHPORT_E = 4,096 ns`.
   - 15 s `s2idle` sleep (`21:24:33 → 21:24:49`): `Package C2` increased by **`15.47 seconds`** (`11,879,659,252 → 11,895,132,224 µs`), while `Package C3..C10 = 0`, `last_hw_sleep = 0`, `slp_s0_residency_usec = 0`, `low_power_idle_* = 0`, `pmc0/pmc1 S0i2.0/1/2 = 0`.
   - Exact PMC failure unchanged: `intel_pmc_core INT33A1:00: CPU did not enter Package C10!!! (Package C10 cnt=0x0)`.
3. **Auto-undo verified:** All 5 `l1_*` flags confirmed back at `0` after test.
4. **Conclusion:** Re-enabling Ethernet ASPM/PCI-PM L1.2 alone did **not** unblock `PC3–PC10` or `s2idle`, even while unplugged on battery with every PCIe link on the motherboard set to `ASPM L1 + L1.1 + L1.2` and `ltr_ignore_all_suspend=Y`. Something deeper is still blocking even `PC2 → PC3`!

### Raw Output (Key Excerpts)
```text
POWER: AC0=0, USBC1=0, USBC2=0, BAT0=96%
ETH LINK ENABLED: clkpm=1 l1_aspm=1 l1_1_aspm=1 l1_2_aspm=1 l1_1_pcipm=1 l1_2_pcipm=1
  LnkCtl: ASPM L1 Enabled | L1SubCtl1: PCI-PM_L1.2+ PCI-PM_L1.1+ ASPM_L1.2+ ASPM_L1.1+
AWAKE (6s): Busy=3.42%/3.17% | SMI=0 | Pkg%pc2=30.16%/35.36% | PC3..10=0.00% | PkgWatt=4.48/4.38W
LTR: SOUTHPORT_B=66560ns | IOE_PMC=6144ns | SOUTHPORT_E=4096ns
15s SLEEP: Package C2: 11879659252 -> 11895132224 (+15.47s) | C3..C10: 0 | last_hw_sleep: 0 | slp_s0: 0
KERNEL: intel_pmc_core INT33A1:00: CPU did not enter Package C10!!! (Package C10 cnt=0x0)
AUTO-UNDO: all l1_* back to 0
```

---

## Check #10 (Test 3) — `i915` DMC / Display C-States (`DC5`/`DC6`), `die_c6_us_show`, `lpm_latch_mode`, & Ethernet Wake-on-LAN

- **Conditions:** Read-only check, unplugged on battery.

### Key Findings
1. **Intel Display Microcontroller (`DMC`) & Display C-States (`DC5`/`DC6`) — CLEARED / WORKING:**
   - `i915/mtl_dmc.bin` `v2.23` loaded (`Pipe A` & `Pipe B` fw loaded).
   - **`DC3 -> DC5 count: 3172`** and **`DC5 -> DC6 allowed count: 3172`** — Display C-states are actively working (not stuck at 0).
2. **Compute Tile Die C6 (`die_c6_us_show`) — CLEARED / WORKING:**
   - `10,763,044,365 µs` (`~10,763 s` ≈ 3 hours) — the CPU compute tile enters Die C6 cleanly.
3. **`lpm_latch_mode`: `[c10] S0i2.0 S0i2.1 S0i2.2 clear`**
   - Explains why `substate_status_registers` had no latched failure column in Test 1: latching triggers on `c10` entry, which has never occurred (`Package C10 = 0`).
4. **Ethernet Wake-on-LAN (`enp44s0`) — CLEARED:**
   - `Supports Wake-on: ug`, currently **`Wake-on: d`** (disabled). Wake-on-LAN is NOT keeping the NIC powered during sleep.
5. **Non-root PCI & Boot Log Audit (same turn):**
   - `mem_sleep`: `[s2idle] deep`.
   - `snd_hda_intel` (`00:1f.3`), `intel-lpss` (`00:15.0/3`), `intel_vpu` (`00:0b.0`), GNA (`00:08.0`), `xhci_hcd` (`00:0d.0`, `00:14.0`), `thunderbolt` (`00:0d.2`), and TBT root port (`00:07.0`) are ALL already in **`D3hot` or `D3cold`**.
   - Only `01:00.0` (`nvme`), `2c:00.0` (`dwmac-motorcomm`), `2d:00.0` (`sdhci-pci`), and `00:14.3` (`iwlwifi`) remain in `D0` while awake.

### Raw Output (Key Excerpts)
```text
i915_dmc_info: DMC initialized: yes | fw loaded: yes (i915/mtl_dmc.bin v2.23) | DC3 -> DC5 count: 3172 | DC5 -> DC6 allowed count: 3172
i915_power_domain_info: Runtime power status: enabled | PW_1=0, PW_2=0, PW_A=1, AUX_A=1, DC_off=1 (active terminal)
pmc_core/die_c6_us_show: 10763044365
pmc_core/lpm_latch_mode: [c10] S0i2.0 S0i2.1 S0i2.2 clear
ethtool enp44s0: Supports Wake-on: ug | Wake-on: d | Link detected: no
```

---

## Check #11 (Test 4) — Awake `pmc_core/ltr_ignore` Bisection (`SOUTHPORT_E`, `IOE_PMC`, `SOUTHPORT_B`)

- **Conditions:** Awake, unplugged on battery, pure PMC LTR-ignore test (`l1_aspm` at default `0`), auto-restored via `ltr_restore` at end.

### Key Findings
1. **HUGE FINDING — `PMC1:SOUTHPORT_E` (index `41`, Kingston NV3 NVMe `4,096 ns`) confirmed to cause `PMC0:IOE_PMC = 6,144 ns` AND burn `~0.7 W` in the SoC right now:**
   - **4b (`41` NOT ignored, `1` ignored):** `PMC0:IOE_PMC = 6,144 ns`, `PkgWatt = 4.71 / 4.55 W` (`Cor = 0.93 / 0.92 W`, `GFX = 0.14 W` → **SoC = `3.64 / 3.49 W`**, mean **`3.56 W`**).
   - **4a (`41` + `25` ignored):** `PMC0:IOE_PMC` immediately jumped ~917× from `6,144 ns` to **`5,636,096 ns` (`5.64 ms`)**, and **`PkgWatt` dropped immediately to `3.98 / 3.92 W`** (`Cor = 0.99 / 0.97 W`, `GFX = 0.15 / 0.12 W` → **SoC = `2.84 / 2.83 W`**, mean **`2.84 W` — an instant `-0.73 W` SoC drop!**).
   - **4c (`1 + 25 + 41` all ignored):** `PMC0:IOE_PMC = 5,636,096 ns`, `PkgWatt = 3.70 / 3.92 W` (`Cor = 0.68 / 0.74 W`, `GFX = 0.14 W` → **SoC = `2.88 / 3.04 W`**).
2. **Yet `PC3 = PC6 = PC8 = PC10` STILL stayed `0.00%` in all three (4a, 4b, 4c):**
   - Even with ALL non-zero LTRs ignored (`1`, `25`, `41`), the package still stayed capped at `PC2` (`32–43%`), matching Test 2B's `s2idle` result (`PC3..PC10 = 0` even with `ltr_ignore_all_suspend=Y`).
   - Confirms TWO separate effects: (a) the NVMe's `4,096 ns` LTR is genuinely costing **`~0.7 W` in the IOE/SoC tile while awake** (separate from PC3–PC10!), AND (b) a non-LTR blocker is STILL holding the package out of `PC3–PC10` in both awake and `s2idle`.
3. **Auto-undo verified:** `1`, `25`, and `41` all confirmed back at `LTR_IGNORE: 0` (`IOE_PMC` returned to `6,144 ns`).

### Raw Output (Key Excerpts)
```text
4a (ignore 41+25): IOE_PMC=5636096ns (IGN=1) | Busy=2.59/2.45% SMI=0 | PC2=37.78/42.67% PC3..10=0.00% | Pkg=3.98/3.92W Cor=0.99/0.97W GFX=0.15/0.12W (SoC ~2.84W)
4b (ignore 1)    : IOE_PMC=6144ns    (IGN=0) | Busy=2.46/2.29% SMI=0 | PC2=42.15/41.60% PC3..10=0.00% | Pkg=4.71/4.55W Cor=0.93/0.92W GFX=0.14/0.14W (SoC ~3.56W)
4c (ignore 1+25+41): IOE_PMC=5636096ns (IGN=1) | Busy=3.34/3.66% SMI=0 | PC2=34.94/32.22% PC3..10=0.00% | Pkg=3.70/3.92W Cor=0.68/0.74W GFX=0.14/0.14W (SoC ~2.96W)
AUTO-UNDO: 1, 25, 41 all LTR_IGNORE: 0 | IOE_PMC back to 6144ns
```

---

## Check #12 (Test 5) — Ethernet `enp44s0` DOWN + `L1/L1.1/L1.2` ON + 15 s `s2idle` (Unplugged)

- **Conditions:** Unplugged on battery, `nmcli device set enp44s0 managed no`, `ip link set enp44s0 down`, Ethernet `l1_* = 1`, 15 s `rtcwake -m freeze -s 15`, auto-reverted cleanly at end.

### Key Findings
1. **Bringing `enp44s0` DOWN + `L1.2` ON did NOT change `PMC0:SOUTHPORT_B` LTR (`66,560 ns`):**
   - `PMC0:SOUTHPORT_B` stayed at exact `0x88418841` (`66,560 ns`), pointing either to the SD card reader (`2d:00.0`) or to the YT6801 PCIe endpoint remaining in `D0` regardless of interface state.
2. **15 s `s2idle` STILL remained stuck in `Package C2` (`PC3..PC10 = 0`):**
   - `Package C2`: `12,111,066,091 → 12,126,615,871` (**+15.55 s** — literally ~99% of the entire 15 s sleep in `PC2`).
   - `Package C3 = C6 = C7 = C8 = C9 = C10 = 0`, `last_hw_sleep = 0`, `slp_s0_residency_usec = 0`, `low_power_idle_* = 0`.
   - Kernel PMC log unchanged: `intel_pmc_core INT33A1:00: CPU did not enter Package C10!!! (Package C10 cnt=0x0)`.
   - Notice: unlike Test 2B, `dwmac-motorcomm` did NOT re-initialize on resume (confirming `enp44s0` really was down and closed during suspend).
3. **Auto-undo verified:** `enp44s0` restored to `<NO-CARRIER,BROADCAST,MULTICAST,UP>` (NM-managed) and `l1_aspm` back to `0`.

### Raw Output (Key Excerpts)
```text
enp44s0 DOWN <BROADCAST,MULTICAST> + l1_*=1
LTR: SOUTHPORT_B=66560ns | IOE_PMC=6144ns | SOUTHPORT_E=4096ns
15s SLEEP: Package C2: 12111066091 -> 12126615871 (+15.55s) | C3..C10: 0 | last_hw_sleep: 0 | slp_s0: 0
KERNEL: intel_pmc_core INT33A1:00: CPU did not enter Package C10!!! (Package C10 cnt=0x0)
AUTO-UNDO: enp44s0 restored <NO-CARRIER,BROADCAST,MULTICAST,UP> | l1_aspm=0
```

---

## Check #13 (Test 6) — Combined Awake Test: Ethernet `L1/L1.1/L1.2` ON + `ltr_ignore` (`1`, `25`, `41`)

- **Conditions:** Awake, unplugged on battery, Ethernet `l1_* = 1` + `ltr_ignore` on `1` (`SOUTHPORT_B`), `25` (`IOE_PMC`), `41` (`SOUTHPORT_E`) simultaneously, 9 s `turbostat`, auto-reverted cleanly at end.

### Key Findings
1. **Reproduced the `~0.7 W` SoC drop from ignoring `SOUTHPORT_E` (`41`):**
   - `PkgWatt = 3.78–4.01 W` (`Cor = 0.75–0.84 W`, `GFX = 0.14 W` → **SoC = `2.89–3.03 W`**), and `UncMHz` dipped to `1400 MHz` on sample 3.
2. **Yet `PMC0:PCIE_DEEP_PM_REQ_STS` STAYED `0` AND `PC3 = PC6 = PC8 = PC10 = 0.00%`:**
   - Even with EVERY PCIe link on the laptop set to `ASPM L1 + L1.1 + L1.2` AND all non-zero LTRs ignored (`1`, `25`, `41`), `PMC0:PCIE_DEEP_PM_REQ_STS` remained `0` (while `PMC1:PCIE_DEEP_PM_REQ_STS = 1`), and `PC3–PC10` remained `0.00%`.
   - *(Note: `Any%C0` was `58–63%` during the awake sample, so background CPU activity also narrowed awake idle windows — however Test 2B and Test 5 had `Any%C0 = 0%` during 15 s `s2idle` and still had `PC3..PC10 = 0`.)*
3. **Auto-undo verified:** `l1_aspm = 0`, `1/25/41` all `LTR_IGNORE: 0`, `IOE_PMC` back to `6,144 ns`.

### Raw Output (Key Excerpts)
```text
PMC FLAGS (with l1_*=1 + ignore 1,25,41):
  PMC0:SPB_PGD0_PG_STS=0 | PMC0:SPB_D3_STS=0 | PMC0:PCIE_DEEP_PM_REQ_STS=0
  PMC1:SPE_PGD0_PG_STS=0 | PMC1:SPE_D3_STS=0 | PMC1:PCIE_DEEP_PM_REQ_STS=1
AWAKE 9s: Busy=3.27/3.41/3.61% Any%C0=59.0/58.2/62.8% GFX%C0=2.7% UncMHz=1500/1500/1400 SMI=0
  Pkg%pc2=31.3/33.1/29.0% | PC3=PC6=PC8=PC10=0.00% | Pkg=4.01/3.78/3.80W Cor=0.84/0.75/0.76W GFX=0.14W
AUTO-UNDO: l1_aspm=0 | 1,25,41 LTR_IGNORE=0
```

---

## Check #14 (Test 7) — SD Card Reader (`2d:00.0` / `sdhci-pci`) Unbind Diagnostic + `intel_lpmd` / `xe` Audit

- **Conditions:** Awake, unplugged on battery, `sdhci-pci` unbound for 2 s and immediately rebound; non-root check of `intel_lpmd` and `xe` driver.

### Key Findings
1. **SD card reader (`0000:2d:00.0` / `sdhci-pci`) unbind — unchanged (inconclusive):**
   - `PMC0:SOUTHPORT_B` stayed at `66,560 ns` (`0x88418841`) and `PMC0:PCIE_DEEP_PM_REQ_STS` stayed `0`. (Unbound PCI devices remain in `D0`, so unchanged is inconclusive rather than a full acquittal.)
   - Auto-rebind verified: `0000:2d:00.0/driver -> sdhci-pci`.
2. **`intel_lpmd` service — CLEARED (inactive config):**
   - Running (`/etc/intel_lpmd/intel_lpmd_config_F6_M197.xml` for Arrow Lake-H `F6_M197`), **but** `PerformanceDef = -1`, `BalancedDef = -1`, `PowersaverDef = -1` (all three modes force-disabled by Fedora 45 default).
3. **Graphics driver (`i915` vs `xe`):**
   - `modinfo xe` lists PCI ID `8086:7D51` in kernel `7.3.10`, but current `i915` already passes `RC6 ≈ 100%`, `PSR2 = DEEP_SLEEP`, `DMC DC5/DC6 = 3,172`, and VA-API decode.
4. **`intel_idle` params:** `max_cstate=9`, `use_acpi=N`, `no_acpi=N`, `no_native=N`, `states_off=0`.

### Raw Output (Key Excerpts)
```text
BEFORE & DURING sdhci-pci unbind: SOUTHPORT_B=66560ns | IOE_PMC=6144ns | SOUTHPORT_E=4096ns | PMC0:PCIE_DEEP_PM_REQ_STS=0
AUTO-UNDO: 0000:2d:00.0/driver -> ../../../../bus/pci/drivers/sdhci-pci
intel_lpmd: active (running), config F6_M197.xml -> PerformanceDef=-1, BalancedDef=-1, PowersaverDef=-1
```

---

## Check #15 (Test 8) — 20 s Quiet NVMe LTR Watch (Read-Only, Zero SSD Commands)

- **Conditions:** Unplugged on battery, 100% read-only (`/sys/block/nvme0n1/stat` + `pmc_core/ltr_show` once per second for 20 s, zero `powermon` / zero NVMe admin commands).

### Key Findings
- **100% PROVEN:** Across **three separate consecutive idle stretches of 4–5 full seconds with literally `0` reads and `0` writes** (`21:58:35–39` = 5 s, `21:58:41–44` = 4 s, `21:58:46–50` = 5 s — well beyond the 2,000 ms `PS3` APST timeout):
  - `PMC1:SOUTHPORT_E` stayed **pinned at `4,096 ns`** for all 20/20 seconds.
  - `PMC0:IOE_PMC` stayed **pinned at `6,144 ns`** for all 20/20 seconds.
  - `PMC0:SOUTHPORT_B` stayed **pinned at `66,560 ns`** for all 20/20 seconds.
- **Combined with Test 4:** Proves the Kingston NV3 SSD (`01:00.0`) never relaxes its `4,096 ns` LTR on its own under the current `PS3`-capped APST table, costing **`~0.73 W`** continuously inside the SoC/IOE tile while awake.

### Raw Output (Key Excerpts)
```text
21:58:35..39 (5 consecutive seconds): RdIO=0 WrIO=0 -> SPE_LTR=4096ns | IOE_LTR=6144ns | SPB_LTR=66560ns
21:58:41..44 (4 consecutive seconds): RdIO=0 WrIO=0 -> SPE_LTR=4096ns | IOE_LTR=6144ns | SPB_LTR=66560ns
21:58:46..50 (5 consecutive seconds): RdIO=0 WrIO=0 -> SPE_LTR=4096ns | IOE_LTR=6144ns | SPB_LTR=66560ns
```

---

## Check #16 (Test 9) — 10 s `s2idle` Kernel X-Ray (`pci_pm_suspend_noirq` + `lpi_check_constraints` + `pm_debug_messages`)

- **Conditions:** Unplugged on battery, ZERO hardware changes — temporary dynamic debug hooks (`pci_pm_suspend_noirq`, `lpi_check_constraints`, `pmc_core_send_ltr_ignore`) + `pm_debug_messages=1` + `warn_on_s0ix_failures=Y` during `rtcwake -m freeze -s 10`. All debug flags verified cleanly reverted (`=_`, `0`, `N`) immediately on wake.

### Key Findings (MAJOR BREAKTHROUGH — Exact `s2idle` Blockers Named by Kernel!)
1. **ACPI `LPS0` & sleep loop worked cleanly (zero spurious wakeups):**
   - `ACPI: \_SB_.PEPD: Successfully transitioned to state screen off -> lps0 ms entry -> lps0 entry`.
   - `Timekeeping suspended for 9.528 seconds` (clean RTC wake via IRQ 9).
   - No ACPI `LPI` constraint violations printed.
2. **Every other device suspended cleanly to `D3hot` / `D3cold`:**
   - **`D3cold`:** `00:0d.0` (`xhci_hcd`), `00:0d.2` (`thunderbolt`), `00:07.0` (`pcieport`).
   - **`D3hot`:** `00:02.0` (`i915`), `00:04.0` (`proc_thermal_pci`), `00:14.0` (`xhci_hcd`), `00:14.3` (`iwlwifi`), `00:15.3` (`intel-lpss`), `00:16.0` (`mei_me`), `00:1f.3` (`snd_hda_intel`), **`2d:00.0` (`sdhci-pci` SD reader entered `D3hot` cleanly!)**.
3. **EXACT THREE PCIe BRANCHES STAYED IN FULL-POWER `D0` (`PCI PM: Skipped`) DURING `s2idle`:**
   - **Culprit #1 — Ethernet `dwmac-motorcomm 0000:2c:00.0` + parent `00:1c.0` (`RP05`):**
     `PCI PM: Suspend power state: D0` / `PCI PM: Skipped`!
   - **Culprit #2 — NVMe SSD `nvme 0000:01:00.0` + parent `00:06.0` (`RP11`):**
     `PCI PM: Suspend power state: D0` / `PCI PM: Skipped`!
   - **Culprit #3 — SD Reader Hotplug Root Port `00:1c.5` (`RP06`):**
     Even though child `2d:00.0` (`sdhci-pci`) entered `D3hot`, its hotplug root port `00:1c.5` stayed `D0` / `PCI PM: Skipped`!
   - *(Note: `00:1f.4` `i801_smbus` also stays `D0` — normal PCH SMBus with `d3cold=0`.)*
4. **Result:** `intel_pmc_core INT33A1:00: CPU did not enter Package C10!!! (Package C10 cnt=0x0)` — `PC2` only, `PC3..PC10 = 0`.

### Raw Output (Key Excerpts)
```text
dwmac-motorcomm 0000:2c:00.0: PCI PM: Suspend power state: D0 | PCI PM: Skipped
pcieport 0000:00:1c.0:        PCI PM: Suspend power state: D0 | PCI PM: Skipped
nvme 0000:01:00.0:            PCI PM: Suspend power state: D0 | PCI PM: Skipped
pcieport 0000:00:06.0:        PCI PM: Suspend power state: D0 | PCI PM: Skipped
sdhci-pci 0000:2d:00.0:       PCI PM: Suspend power state: D3hot
pcieport 0000:00:1c.5:        PCI PM: Suspend power state: D0 | PCI PM: Skipped
(All others: i915, iwlwifi, mei_me, snd_hda_intel, intel-lpss, xhci, thunderbolt = D3hot/D3cold)
ACPI: \_SB_.PEPD: screen off -> lps0 ms entry -> lps0 entry | Timekeeping suspended for 9.528s
intel_pmc_core INT33A1:00: CPU did not enter Package C10!!! (Package C10 cnt=0x0)
FLAGS REVERTED: all dyndbg =_, pm_debug_messages=0, warn_on_s0ix_failures=N
```

---

## Root-Cause Proof (Kernel `v7.3.10` Source + BIOS `SSDT16` AML Verification)

Follow-up read-only verification against exact upstream/Fedora `v7.3.10` source and `/sys/firmware/acpi/tables/SSDT16` explains **100%** of the three `PCI PM: Suspend power state: D0 / Skipped` lines captured in Test 9:

### 1. Upstream Linux `7.3.10` Kernel Bug — `dwmac-motorcomm` / `stmmac_libpci.c` (Ethernet `2c:00.0` + `00:1c.0`)
- **`drivers/net/ethernet/stmicro/stmmac/dwmac-motorcomm.c`:** sets `plat->suspend = stmmac_pci_plat_suspend;` (and also calls `pci_disable_link_state(pdev, PCIE_LINK_STATE_L1)` in probe).
- **`drivers/net/ethernet/stmicro/stmmac/stmmac_libpci.c`:**
  ```c
  int stmmac_pci_plat_suspend(struct device *dev, void *bsp_priv)
  {
      struct pci_dev *pdev = to_pci_dev(dev);
      int ret = pci_save_state(pdev);
      if (ret) return ret;
      pci_disable_device(pdev);
      pci_wake_from_d3(pdev, true);
      return 0; /* BUG: never calls pci_set_power_state(pdev, PCI_D3hot)! */
  }
  ```
- Because `stmmac_pci_plat_suspend()` calls `pci_save_state(pdev)` (`state_saved = true`) **without** calling `pci_set_power_state(pdev, PCI_D3hot)`, PCI core `pci_pm_suspend_noirq()` sees `state_saved == true` and skips `pci_prepare_to_sleep()`.
- Result: `2c:00.0` stays in **`D0`**, which sets `skip_bus_pm = true` on parent root port `00:1c.0` (`RP05`, whose BIOS `SSDT16` `_S0W` actually returns `D3cold`/`D3hot` based on `YTLN`!). `LNXPOWER:01` (`\_SB_.PC00.RP05.PXP_`) stays `status=1`.
- Explains directly why TUXEDO Computers had to revert Intel laptops off mainline `dwmac-motorcomm` back to their DKMS `yt6801` driver.

### 2. Slimbook/Tongfang BIOS `N.1.17GOS11` ACPI Bug — `SSDT16` `RP11.PXSX._S0W` (NVMe `01:00.0` + `00:06.0`)
- BIOS `DSDT` sets `StorageD3Enable = 1`, triggering `NVME_QUIRK_SIMPLE_SUSPEND` (`nvme_disable_prepare_reset()`), which skips host-managed NVMe `PS4` and relies on PCI/ACPI to put `01:00.0` into `D3`.
- **HOWEVER**, decoding `/sys/firmware/acpi/tables/SSDT16` at offset `16849` (`\_SB_.PC00.RP11.PXSX._S0W`) reveals a hardcoded **`Return (Zero)` (`a4 00` = `D0`)** placed as the very first instruction of `_S0W` (rendering the original `If (CondRefOf (^^RD3C))` check unreachable dead code):
  ```text
  16849: 14 32 5f 53 30 57 00  -> Method (_S0W, 0)
  16856: a4 00                 -> Return (Zero)   [hardcoded D0!]
  16858: a0 26 5b 12 5e 5e 52 44 33 43 ... -> unreachable If (CondRefOf(^^RD3C)) ...
  ```
- Result: Worst of both worlds — `nvme` skips NVMe `PS4` because of `simple_suspend`, AND `acpi_pci_choose_state()` returns `PCI_D0` because `_S0W` unconditionally returns `0`! Both `01:00.0` and parent `00:06.0` (`RP11`) stay in **`D0`** (`PCI PM: Skipped`) during `s2idle`.

### 3. SD Reader Root Port `00:1c.5` (`RP06`) — Hotplug Slot + BIOS `RD3C`
- Child `2d:00.0` (`sdhci-pci`) cleanly enters **`D3hot`** during `s2idle`.
- Parent `00:1c.5` (`RP06`, `pciehp: Slot #5`) stays in `D0` (`PCI PM: Skipped`), and `SSDT16` `RP06._S0W` (`offset 15000`) returns `D3cold` (`0x04`) only if BIOS variable `RD3C == 2`, otherwise `Return (Zero)` (`D0`). (`LNXPOWER:02` & `LNXPOWER:03` both read `status=0`.)

---

## Cross-Check — Claude's `eth_d3cold_test` (`logs/20261223_claude_readonly/eth_d3cold_test.txt`, 22:32)

Independent test run by Claude detaching `dwmac-motorcomm` and dropping `00:1c.0` + `2c:00.0` into **`D3cold`**, then running a 20 s awake check + 20 s `s2idle` (`rtcwake -m freeze`):

### Key Findings (100% Confirmation of the Two-Lock Door!)
1. **LOCK #1 CONFIRMED — Putting Ethernet (`00:1c.0` + `2c:00.0`) into `D3cold` IMMEDIATELY UNLOCKED `PACKAGE C10` FOR THE FIRST TIME SINCE BOOT:**
   - Before: `Package C6 = 0`, `C8 = 0`, `C10 = 0`.
   - After 20 s `s2idle` with Ethernet in `D3cold`: **`Package C10 = 18.68 s` (93% of sleep!)**, **`Package C8 = 1.67 s`**, `Package C6 = 413 µs`, `Package C2` only `+0.38 s`!
   - **`pmc0: SPB_PGD0_PG_STS` flipped to `Yes` (`1`)** — proving Ethernet (NOT the SD card reader `2d:00.0`!) was the `SPB` blocker, and proving `MSR_PKGC*_IRTL = 0 (NOTvalid)` does **not** block `PC6`/`PC8`/`PC10`!
2. **LOCK #2 CONFIRMED BY PMC'S OWN `SLP_S0` BLOCKER DUMP:**
   - Because `PC10` succeeded for the first time, `intel_pmc_core` finally printed the `SLP_S0` failure registers:
     - `PMC0` (SoC tile): **`SPB_PGD0_PG_STS = 1`**, **`CPU_C10_REQ_STS = 1`**, **`PCIE_DEEP_PM_REQ_STS = 1`**, **`VNN_SOC_REQ_STS = 1`**, `CNVI_D3 = 1`, `LPSS_D3 = 1`, all `SBR*`/`PSF*` = `1` — **100% green EXCEPT `PMC0:IOE_COND_MET_S02I2_{0,1,2}_REQ_STS = 0`!**
     - `PMC1` (IOE tile): **`nvme 0000:01:00.0` + `00:06.0` still stayed in `D0` (`PCI PM: Skipped`)**, keeping **`PMC1:SPE_PGD0_PG_STS = 0`** (`0x5e5560f2` bit 10 = 0) and blocking `SLP_S0` (`S0ix cnt = 0`) right at the final gate!
   - Also proves **`00:1c.5` (`RP06` SD root port in `D0`) did NOT block `Package C10` or `PMC0`!**
3. **Awake with Ethernet in `D3cold` (Section C):**
   - `PkgWatt` dropped only `~0.15 W` (`4.61 → 4.46 W`) and awake `PC3..PC10` stayed `0.00%` because `pmc1: SPE_PGD0_PG_STS` (NVMe `4,096 ns` LTR) was still blocking (plus `Any%C0 = 47.6%`).
4. **Side effect to note:** Claude's undo tried to rebind `dwmac-motorcomm` while `00:1c.0` was still waking (`D3hot/suspending`), causing `User ID: 0xff` / `probe failed with error -5`, leaving `enp44s0` currently unbound (harmless on Wi-Fi; clears on reboot).

### Additional Findings from Claude's `SLEEP-INVESTIGATION.md` (22:39) & `nvme_link_info.txt` (22:49)
- **Public confirmation on identical model (`omacom/omarchy-pkgs` PR #4589 & #5711, Dec 2026):** Slimbook Executive-14-UC2 (i7-255H, `YT6801 rev 01`) went from `0% PC10` / `9.48 W` idle to `~90% PC10` / `6.51 W` (`2.6–3.1 W` in PR #5711) with a runtime-PM patch to `dwmac-motorcomm` enabling `D3cold` on `2c:00.0` + `00:1c.0` (ASPM L1/L1SS reported broken on `YT6801 rev 01`; plug-in wake ≤5 s).
- **Exact `S0i2.0` latched status at `PC10` entry:** 101/116 requirements met. Unmet 15 are `pmc1: SPE_PGD0_PG_STS` (NVMe `D0`) + its cascades (`SBR0–4`, `IOE_D2D_PGD1`, `AON3`, `IOE_COND_MET_S02I2_0`), plus one open question: `pmc0: ITSS_CLK_SRC_REQ_STS`.
- **Bonus fan leak spotted:** `thermald` switched thermal zones to `user_space` then exited (*"Unsupported cpu model"*) without restoring them, leaving ACPI fans (`FN03`/`FN04`) latched on even across sleep.
- **BIOS `RD3C` values:** `RD3C = 2` on every root port except `RP06` (SD reader, `RD3C = 1`).
- **`nvme_link_info.txt` (22:49):** Confirms `00:06.0` & `01:00.0` both have `L1.1/L1.2` enabled (`LTR1.2_Threshold = 116,736 ns`), `Max snoop latency = 15.7 ms`, `rtd3r = 100 ms`, `rtd3e = 500 ms`, `Non-Operational Power State Permissive Supported`, and APST capped at `PS3` (`2000 ms`).

### Additional Findings from Claude's `SLEEP-INVESTIGATION.md` §10 (23:08)
- **HPET left running by BIOS (`ITSS_CLK_SRC_REQ_STS` suspect!):** Boot log prints `hpet: HPET dysfunctional in PC10. Force disabled.`, causing Linux `hpet_enable()` to return early without clearing the BIOS's `ENABLE_CNF = 1` bit. Read-only `/dev/mem` inspection confirmed HPET `GEN_CONF = 0x1` has been ticking at 19.2 MHz since boot (unused by Linux, which uses `tsc`). Community S0ix debugging (`labrouss/S0ixStandby` PR #11) found clearing `ENABLE_CNF` satisfies `ITSS_CLK_SRC_REQ_STS`.
- **Exact Kingston NV3 precedent (Framework 12 #85433):** On a Kingston NV3, `StorageD3Enable` left the link in L1 (no L1.2); an SSDT enabling root-port `D3cold` (`RD3C = 2`, fixing `_S0W = Return(0)`) achieved **99.8% S0ix**. Also noted: `nvme.noacpi=1` keeps the SSD in `D0` (`PS4`), where ASPM L1.2 still requires LTR ≥ `116,736 ns`, so `nvme.noacpi=1` may not help unless `PS4` raises the `4,096 ns` LTR.
- **Claude test suite approved (~23:00):** Tests A (Ethernet clean off/on), B (NVMe `LTR1.2_Threshold` awake), C (HPET stop awake), S1–S3 (20 s sleeps), logging to `20261223_claude_readonly/tests/`.

### Claude Test Suite Results (`20261223_claude_readonly/tests/run_all.txt`, 23:21–23:23)
All 6 temporary tests completed and **100% cleanly auto-restored** (Ethernet `enp44s0` is back online & bound to `dwmac-motorcomm`, NVMe L1SS restored, HPET restarted, SSD error registers all `00000000`):
1. **Test A (Ethernet off/on ×2) — PASS:** Removing `2c:00.0` drops `00:1c.0` into `D3cold`; waking `00:1c.0` + PCI rescan cleanly restores `enp44s0` (`xx:xx:xx:xx:xx:xx`, valid BAR0) both times.
2. **Test C (HPET stop) — 100% CONFIRMED (`ITSS_CLK_SRC_REQ_STS` SOLVED!):**
   - Baseline awake: `pmc0:ITSS_CLK_SRC_REQ_STS = Yes` in `0/40` samples.
   - HPET stopped (`GEN_CONF = 0x0`): **`pmc0:ITSS_CLK_SRC_REQ_STS = Yes` in `40/40` samples!**
   - In sleep **S3** (HPET stopped): **`pmc0: ITSS_CLK_SRC_REQ_STS` completely disappeared from the unmet `S0i2.0` list!**
3. **Test B & S2 (NVMe `LTR1.2_Threshold` lowered `116,736 ns → 1,024 ns`) — CLEAN NEGATIVE (proves `D3cold` needed):**
   - `pmc1:SPE_PGD0_PG_STS = Yes` stayed `0/40` awake AND stayed unmet in S2/S3 (zero SSD errors, direct reads ~4 ms).
   - Proves lowering `LTR1.2_Threshold` alone cannot close `SPE_PGD0` while the Kingston NV3 stays in `D0`; putting `01:00.0`/`00:06.0` into `D3cold` (fixing BIOS `RP11.PXSX._S0W = Return(0)`) is required for `S0ix`.
4. **Sleeps S1 / S2 / S3 (20 s each, Ethernet off):**
   - All 3 hit **`Package C10` for ~18–19 s** (`S1: +18.55 s`, `S2: +18.01 s`, `S3: +17.79 s`), `PC8 +1.67 s`, `PC2` only `+0.29–0.31 s`.
   - In **S3** (Ethernet off + HPET stopped), **`S0ix` (`SLP_S0`) had literally ONLY ONE remaining root blocker: `pmc1: SPE_PGD0_PG_STS` (NVMe `01:00.0`/`00:06.0` in `D0`)** and its direct IOE/SoC cascades (`SBR0–4`, `IOE_D2D_PGD1`, `AON3`, `REF_PLL`, `FABRIC_PLL`, `IOE_COND_MET_S02I2_0`, `ARC_IDLE`).
