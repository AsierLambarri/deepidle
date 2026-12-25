# Hardware Audit & Power Analysis Notes

## Guiding Principle: Fix Leaks, Don't Cripple Performance

The goal of `powershock` is **not** to choke the CPU (`no_turbo=1`), kill responsiveness, or degrade user experience with aggressive power-saver throttling. Instead, we aim to:
1. **Eliminate genuine power leaks** where idle/unplugged hardware refuses to sleep (e.g., unplugged Ethernet/SD card controllers staying permanently active, PCIe ASPM disabled, Intel SoC blocked from `PC8`/`PC10`).
2. **Use event-driven wake/sleep as designed** — unused ports/devices drop to low power when idle and wake immediately (~0 perceived latency) on plug-in or demand, returning to sleep once disconnected.
3. **Prefer zero-downside efficiency wins** — Package C8/C10 deep sleep (~1 ms firmware-declared wake to full 5.1 GHz turbo — imperceptible to humans), hardware video decode (VA-API on `gt1` instead of CPU), and Panel Self Refresh (PSR) — keeping full performance and snappiness intact.

---

Target system audited on **2026-12-22** (verified against Fedora kernel `7.3.10-300.fc45` on 2026-12-23; no system power configs modified yet):
- **Machine:** Slimbook Executive 14 (`Executive-14-UC2`, BIOS `N.1.17GOS11`, EC `1.20`)
- **OS / Kernel:** Fedora Linux 45 (KDE Plasma 6.8.4 Wayland) · Linux `7.3.10-300.fc45.x86_64` (initially booted on `7.3.9-300.fc45`)
- **Reference laptop:** LG Gram 13Z990 (2019 · Core i5-8265U · 72 Wh battery new · 13.3″ 1080p 60 Hz IPS)

---

## 1. Slimbook Executive 14 vs. LG Gram 13Z990

| Subsystem | Slimbook Executive 14 (UC2) | LG Gram 13Z990 (2019) |
| --- | --- | --- |
| **Battery (new)** | **99.1 Wh** (`6400 mAh @ 15.48 V`, 0 cycles) — **+37.5% larger** | **72 Wh** (`~9450 mAh @ 7.7 V`, 4-cell) |
| **CPU** | Intel Core Ultra 7 255H (Arrow Lake-H, TSMC 3nm) | Intel Core i5-8265U (Whiskey Lake-U, 14nm) |
| **Core Layout** | 16C / 16T: **6 P-cores** (`cpu0-5`, base 2.0 GHz / 5.1 turbo) + **8 E-cores** (`cpu6-13`, base 1.4 / 4.4) + **2 LP E-cores** (`cpu14-15`, base 0.7 / 2.5, SoC tile) | 4C / 8T (up to 3.9 GHz) |
| **CPU TDP** | 28 W base / up to 115 W max turbo | 15 W base / ~25 W turbo |
| **GPU** | Intel Arc Pro 130T/140T iGPU only (**no discrete GPU**) | Intel UHD Graphics 620 iGPU |
| **Display Panel** | 14.0″ **CSOT `MNE007ZA3-2`** (`CSW1431`), IPS-type LTPS/Oxide LCD, **matte** | 13.3″ IPS LCD, typically glossy |
| **Resolution / Area** | **2880 × 1800** (16:10, ~243 PPI, 5.18M px = **2.5×** pixels; 301×188 mm = **~14% larger**) | 1920 × 1080 (16:9, ~166 PPI, 2.07M px) |
| **Refresh Rate** | **60 Hz / 120 Hz** (EDID VRR range `30–120 Hz`) | 60 Hz only |
| **Brightness / Contrast** | 400 nits typ. / up to ~500 nits tested, ~1350–1500:1, 100% sRGB, 10-bit (8-bit+FRC) | ~300–315 nits, ~1000–1100:1, ~95–97% sRGB |

### Power Budget Math
- If the LG Gram 13Z990 draws **~4.5–6 W** in light use on a 72 Wh battery, that yields **12–16 hours** new.
- Because the Slimbook carries **99.1 Wh (+27 Wh headroom)**, matching **13–16 hours** only requires getting light-use average draw down to **~6–7.5 W** (and **~5.5–6 W** pushes past 16 hours).

---

## 2. Current Stock State Audited Before Any Changes

### Power Management Stack
- **Active daemon:** Fedora's `tuned` (`2.29.0`) + `tuned-ppd` integrated with KDE PowerDevil (`6.8.4`) + `thermald` (`2.5.13`).
- **Slimbook kernel/CLI stack:** `akmod-slimbook-qc71` (`qc71_laptop`) + `libslimbook1` (`slimbookctl`). `slimbook-service` was already removed (see `~/bioshock/SYSTEM_NOTES.md`).
- **Observed `tuned` profile during audit:** `powersave` (KDE *Power Saver*):
  - `scaling_driver=intel_pstate`, `scaling_governor=powersave`, `energy_performance_preference=power`
  - `no_turbo=1` (`boost=0`), `hwp_dynamic_boost=0`
  - `panel_power_savings=3`, `snd_hda_intel` `power_save=10`
  - `vm.dirty_writeback_centisecs=1500`, `kernel.nmi_watchdog=0`

### Graphics & Video Decode (`i915` vs. `xe`, VA-API)
- **Active DRM driver:** `i915` (module `xe` is loaded with 0 users).
- **Two GPU tiles exposed under `/sys/class/drm/card1/gt/`:**
  - `gt0` — Render/Compute (`800–2250 MHz`, RC6 counter available)
  - `gt1` — **Media / Video Decode tile** (`100–1300 MHz`, RC6 counter available). Watching `gt1` frequency & RC6 residency during YouTube runs proves whether hardware video decode is actually used.
- **VA-API (`vainfo` audit):**
  - Loaded `/usr/lib64/dri/iHD_drv_video.so` (`libva-intel-media-driver-26.3.5`, Fedora free build).
  - **Supported in HW:** `VP8`, `VP9` (Profiles 0–3), `AV1` (Profile 0), `MPEG2`, `JPEG`.
  - **NOT supported in Fedora free build:** `H.264` and `HEVC` (would require RPM Fusion `intel-media-driver` if needed for H.264/HEVC sites; YouTube primarily serves AV1/VP9, which *are* supported if the browser uses VA-API).

---

## 3. Suspected Power Leaks & Tuning Hypotheses (To Verify Against Baseline)

Do **not** blindly apply these until baseline runs confirm their real-world impact!

### A. Display Subsystem (estimated ~2–4 W leverage)
1. **120 Hz vs. 60 Hz:** Running `2880×1800 @ 120 Hz` typically adds ~1–2 W over `60 Hz` on Wayland (panel + display engine + memory clocks). Note: `~/bioshock/bioshock.conf` already targets `60 Hz` as default; AC/battery auto-switching (`120 Hz` on AC ↔ `60 Hz` on battery) is an easy follow-up.
2. **Backlight curve (30% vs. 65% vs. 100%):** Measured directly by the three baseline runs! At `30%` (`intel_backlight` ~57600/192000), brightness is roughly ~150 nits (comparable to ~50% on the LG Gram's 300-nit screen).
3. **Panel Self Refresh (PSR1/PSR2):** Needs verification via `/sys/kernel/debug/dri/1/i915_psr_status` (requires root). If PSR isn't activating or is disabled, static desktop/reading scenes waste 0.5–2 W.
4. **Native resolution:** Keep `2880×1800` with KDE scaling; lowering resolution does not meaningfully cut LCD panel power.
5. **Keyboard backlight:** Ensure 0% on battery (~0.5–1 W saved).

### B. CPU, `qc71_laptop` EC, & Arrow Lake-H Turbo vs. RAPL
1. **Disconnected EC profile:** `qc71_laptop` does **not** expose `/sys/firmware/acpi/platform_profile`, so `tuned`'s `[acpi] platform_profile=low-power|quiet` silently does nothing. During the audit (even in KDE Power Saver):
   - `/sys/devices/platform/qc71_laptop/performance_mode` remained **`2`** (`balanced`), `silent_mode=0`, fan spinning at ~2,000 RPM.
   - RAPL package limits (`intel-rapl:0`) stayed wide open at **90 W / 90 W** (`custom_tdp: 0 0 0`).
   - `slimbook.h` defines `performance_mode`: `1` = Silent / Energy Saver, `2` = Balanced, `3` = Performance, plus `custom_tdp` (`PL1 PL2 PL4`) controllable via `qc71_laptop` / `slimbookctl set-custom-tdp`.
2. **`no_turbo=1` trade-off on Arrow Lake-H:**
   - `tuned`'s stock `powersave` sets `boost=0` (`no_turbo=1`), clamping **LP E-cores (`cpu14-15`) to 700 MHz**, E-cores (`cpu6-13`) to 1.4 GHz, and P-cores (`cpu0-5`) to 2.0 GHz.
   - Because LP E-cores reside on the **SoC tile** (allowing the main Compute Tile to stay power-gated for light workloads), clamping them at 700 MHz might hurt race-to-idle or spill work onto P-cores.
   - **Experiment after baseline:** Compare stock `no_turbo=1` vs. `boost=1` + `epp=power` + strict RAPL/EC cap (`PL1=12–15 W`, `PL2=20–25 W`).

### C. Hidden PCIe & Platform Leaks Verified Against Kernel `7.3.10` Source
1. **Motorcomm YT6801 Gigabit Ethernet (`0000:2c:00.0`, `dwmac-motorcomm`, parent root port `0000:00:1c.0`):**
   - `dwmac-motorcomm.c` explicitly calls `pci_disable_link_state(pdev, PCIE_LINK_STATE_L1)` in probe (disabling `L1`, `L1.1`, and `L1.2` for both ASPM and PCI-PM) as a safety workaround for desktop add-in cards. Because this link has no `L0s`, it sits in full-power `L0` while in `D0`.
   - TUXEDO independently confirmed that the mainline YT6801 driver causes significantly increased suspend power drain on Intel Tongfang laptops.
   - Note: writing `power/control=auto` while `dwmac-motorcomm` is bound is a **no-op** (the driver never drops the PCI core's probe-time runtime-PM reference, and NetworkManager keeps `enp44s0` UP waiting for a cable). Re-enabling `l1_*` per-device via sysfs is the clean reversible test.
2. **Genesys Logic `GL9767` SD Card Reader (`0000:2d:00.0`, `sdhci-pci`, parent root port `0000:00:1c.5`):**
   - `ASPM L1 + L1.1 + L1.2` are already enabled in hardware, and kernel `7.3.10` includes the `GL9767` low-power negotiation fix.
   - However, `sdhci_gl9767` in `sdhci-pci-gli.c` does **not** set `.allow_runtime_pm = true`, and its parent `0000:00:1c.5` is a native PCIe hot-plug slot (`pciehp: Slot #5`), so writing `power/control=auto` to either is a **no-op**.
3. **Kingston NV3 NVMe SSD (`0000:01:00.0`, `SM2268XT2`, parent root port `0000:00:06.0`):**
   - `ASPM L1 + L1.1 + L1.2` are enabled; `nvme-pci` does not use PCI runtime PM (`control=on` is normal).
   - APST currently shifts `PS0–2 → PS3` after `2000 ms` and excludes `PS4` (`enlat=50 ms + exlat=100 ms = 150 ms`) because of **`nvme_core.apst_secondary_latency_tol_us=100000`** (NOT `default_ps_max_latency_us`, which checks `exlat` alone and already passes `100 ms <= 100 ms`).
   - Caution: both `PS3` and `PS4` declare the same `0.30 W` max power, and older Silicon Motion–based Kingston drives (KC2000/A2000) required `NVME_QUIRK_NO_DEEPEST_PS` in Linux. Observe whether `PS3` already relaxes LTR when truly idle before ever touching `PS4`.
4. **Already clean (no action expected):**
   - Audio (`snd_hda_intel`): `auto`, `suspended` (`power_save=10`) when not playing.
   - USB webcam, internal hubs, and Intel AX211 Bluetooth (`8087:0033`): all `auto`, `suspended` (Bluetooth soft-blocked).
   - NPU (`0000:00:0b.0`), GNA (`0000:00:08.0`, forced D3hot by `arl_h_d3_fixup`), Thunderbolt (`0000:00:0d.2`, root port `0000:00:07.0` D3cold), xHCI, I2C, MEI, SMBus: all suspending cleanly.
   - Intel `CNVi` Wi-Fi (`0000:00:14.3`): `iw` `power_save: on`, `PMC0:CNV LTR = 0`.
   - Display `PSR2`: enters `DEEP_SLEEP` cleanly on a static desktop.

---

## 4. Confirmed Findings from Calibration, Baselines & Independent Audits (2026-12-23)

Measured on battery at **30% brightness**, stock `tuned=balanced-battery` (`EC=2`, `no_turbo=0`), idle desktop (`0.14%` CPU busy):

- **Total idle wall draw (`BAT0`):** **`9.11 W`** (~10.9 h sitting completely idle on 99.1 Wh).
  - **CPU Cores (`CorWatt`):** `0.71–0.76 W` (cores spend 87–97% of idle time in `C3_ACPI`, but 0.75 W is still plausibly elevated as part of the package being stuck at `PC2`).
  - **Intel Arc iGPU (`GFXWatt`):** `0.0005 W` — healthy (`gt0 RC6 = 99.95%`, `gt1 RC6 = 100.0%`).
  - **Intel SoC / Uncore (`Pkg − Cor − GFX`):** **`3.51 W`** — **PROVEN LEAK #1.** `pmc_core` and `turbostat` confirmed **`Package C3 = C6 = C8 = C10 = 0`** since boot (`PC2` only, `UncMHz = 1500 MHz` during video).
  - **Rest-of-System (`BAT0 − Pkg`):** **`4.88 W`** — 30% display backlight/panel + DDR5 (likely out of deep self-refresh while stuck in `PC2`) + active peripherals + fan + VR losses.
- **Broken lid-closed sleep (`s2idle` / `S0ix` — BIGGEST NEW FINDING from Claude's audit):**
  - Over a 97-minute lid-closed suspend (`13:35 → 15:11`), **`total_hw_sleep = 0`** and **LPIT CPU/system sleep residency = `0`**, draining **`~2.6–3.1 W`** while asleep (~21–25% of battery overnight, vs. well under 1 W when S0ix works).
  - Because `ltr_ignore_all_suspend=Y` ignored both `SOUTHPORT_B` and `SOUTHPORT_E` during suspend (keeping only ME index 6), the remaining suspend blocker is very likely non-LTR — leading candidates are Ethernet's disabled `L1/L1.2` and NVMe's BIOS-requested `simple_suspend`.
- **Monitor self-overhead (`full_cal`, 45s blocks, ABBA interleaved):**
  - **Honest quote:** **`< 0.3 W` wall (below 45 s block noise floor), `~19 mW` CPU core** (`36–37 mJ/sample`, $R^2 = 0.991$ in `full_cal`; wall round-to-round spread was up to `0.73 W`, so sub-0.3 W wall deltas are not resolved).
  - **Hidden observer effects caught and fixed in `powermon.py`:** per-sample NVMe `temp1_input` issued an uncached SMART admin command every 2 s (now snapshot-only by default), live logs flushed to SSD (now staged in `/dev/shm` RAM), and per-2s EC/ACPI/SMBus reads (now throttled via `--fw-interval 30`, testable vs `0` to check the ~1 SMI/2s rate).
