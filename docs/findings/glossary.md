# powershock · Plain-English Hardware & Power Dictionary

A running glossary of every hardware, kernel, and power-management term that comes up during our investigation of the **Slimbook Executive 14 (Intel Core Ultra 7 255H)** on **Fedora KDE**.

---

## CPU & Whole-Chip Sleep States

- **Core C-states (`C1`, `C2`, `C3`, `C6`, `C7`):** Sleep levels for an **individual CPU core** when it has no work to do. Your individual cores are already sleeping cleanly (`~99%` in `C3ACPI` at idle).
- **Package C-states (`PC2`, `PC3`, `PC6`, `PC8`, `PC10`):** Sleep levels for the **entire Intel chip package** (all cores + memory controller + internal bus + PCIe hub together). Higher number = deeper sleep = less power:
  - **`PC2`:** Very light nap. Individual cores can sleep, but the shared bus/Uncore stays awake (pinned at `1500 MHz` on your laptop, burning ~3.5 W nonstop).
  - **`PC3` / `PC6`:** Deeper chip sleep where shared caches and internal buses start powering down.
  - **`PC8` / `PC10`:** Deepest active-idle sleep (firmware declares `~1.05 ms` worst-case wake to full 5.1 GHz turbo — imperceptible to humans). Powers down almost the entire chip and allows DDR5 RAM to enter deep self-refresh — zero practical performance or latency loss.
- **SoC / Uncore:** Everything on the Intel chip *outside* the CPU cores and graphics — memory controller, internal interconnect/fabric, PCIe controller, and power manager.
- **Arrow Lake Core Clusters (`P-cores`, `E-cores`, `LP E-cores`):**
  - **P-cores (`cpu0–5`):** 6 fast Performance cores for heavy work (up to 5.1 GHz).
  - **E-cores (`cpu6–13`):** 8 Efficient cores for multi-threaded/background work.
  - **LP E-cores (`cpu14–15`):** 2 Low-Power Efficient cores on the SoC tile so light work can run while the main CPU compute tile stays asleep.
- **`RAPL` (Running Average Power Limit):** Built-in Intel hardware energy meters (`energy_uj`) that report exact microjoule power draw for `package` (whole chip), `core` (CPU cores), `uncore`/`GFX` (integrated graphics), and `psys` (platform).
- **`Rest-of-System` (`Battery W − RAPL Package W`):** Everything on the laptop *outside* the Intel chip — screen panel & backlight, DDR5 RAM, NVMe SSD, Wi-Fi/Ethernet/SD chips, fans, and voltage-regulator (VR) losses.

---

## Intel Power Management Controller (`pmc_core`) & Sleep Blockers

- **`pmc_core` (Power Management Controller):** The hardware "traffic cop" inside your Intel chip that decides whether every component is quiet enough to let the whole chip enter `PC3`–`PC10`.
  - **`PMC0`:** The traffic cop on the main **SoC tile** (handles USB, Wi-Fi, Audio, and PCIe ports like Ethernet and SD reader).
  - **`PMC1` (`IOE_PMC`):** The traffic cop on the **I/O Extender (IOE) tile** (a separate chiplet on Arrow Lake that handles fast PCIe lanes like your NVMe SSD and Thunderbolt).
- **`SOUTHPORT_A..G` (`SPA`..`SPG`):** Intel's internal names for groups of PCIe Root Ports (the internal sockets connecting motherboard chips to the CPU):
  - **`PMC0:SOUTHPORT_B` (`SPB`):** Root Ports 5–8 on the SoC tile — on your laptop, **Motorcomm YT6801 Ethernet (`00:1c.0` → `2c:00.0`)** and **Genesys SD Card Reader (`00:1c.5` → `2d:00.0`)**.
  - **`PMC1:SOUTHPORT_E` (`SPE`):** Fast x4 PCIe port on the IOE tile — on your laptop, **Kingston NV3 NVMe SSD (`00:06.0` → `01:00.0`)**.
- **`LTR` (Latency Tolerance Reporting):** A hardware "how fast do I need you to wake up?" signal that each PCIe device sends to `pmc_core` in nanoseconds (`ns`):
  - If a device reports a **large** LTR (or goes to sleep), it tells the CPU: *"Take your time waking up, go into deep `PC8`/`PC10` sleep!"*
  - If even **one** device reports a **tiny** LTR (like `4,096 ns` = 4.1 microseconds, or `66,560 ns` = 66.6 microseconds), `pmc_core` **refuses** to enter `PC3`–`PC10` because waking from deep sleep takes longer than that tiny budget.
- **Power Gating (`PG_STS`, `pch_ip_power_gating_status`):** Physically cutting voltage to an unused internal hardware block (`1` / `Off` = power-gated/asleep; `0` / `On` = powered awake).

---

## PCIe, Storage & Peripherals

- **`PCIe` (PCI Express):** The high-speed internal bus connecting devices like your NVMe SSD, Ethernet controller, SD card reader, and Wi-Fi card to the Intel chip.
- **`ASPM` (`L0s`, `L1`, `L1.1`, `L1.2` — Active State Power Management):** Automatic link-level sleep states for PCIe lanes when no packets are being sent. `L1.2` turns off almost everything including the reference clock (`CLKREQ#`) and is the usual way PCIe links let Intel chips enter `PC8`/`PC10`.
- **Runtime PM (`power/control`: `on` vs `auto`) & `D0` / `D3` (`D3hot`, `D3cold`):**
  - `D0` = fully powered on; `D3hot` = asleep but still powered; `D3cold` = main power cut.
  - `power/control=on` forces Linux to hold a wake reference keeping the device in `D0`.
  - `power/control=auto` removes that user-space block, **only letting the device enter `D3` if its kernel driver actually implements runtime PM and releases its own wake references** (`dwmac-motorcomm`, `sdhci_gl9767`, and `nvme` do not).
- **`NVMe APST` (Autonomous Power State Transitions):** Built-in SSD power management where the NVMe drive automatically shifts down through its own sleep gears (`PS0` active → `PS1`–`PS2` lower-power active → `PS3`–`PS4` deep non-operational sleep) after a set idle delay, waking automatically on the next read/write.
  - **`PS0`–`PS4` (NVMe Power States):** Your Kingston NV3 has 5 gears (`PS0` = 5 W max down to `PS3` and `PS4`, both declared `0.30 W` max).
  - **`enlat` / `exlat` (Entry / Exit Latency):** Time (in microseconds `µs`) the SSD takes to enter and wake up from a power state. Linux first checks `exlat <= default_ps_max_latency_us` (`100 ms` default — `PS4`'s `100 ms` exit passes), and then checks **`enlat + exlat`** against `apst_primary_latency_tol_us` (`15 ms` → after `100 ms` idle) and **`apst_secondary_latency_tol_us`** (`100 ms` → after `2000 ms` idle). Your Kingston NV3's `PS4` (`50 + 100 = 150 ms`) is excluded by `apst_secondary_latency_tol_us`.
  - **`ITPT` / `ITPS`:** *Idle Time Prior to Transition* (how many ms the disk must sit idle before shifting down) and *Idle Transition Power State* (which gear it shifts into).
  - **`HMB` (Host Memory Buffer):** Because the Kingston NV3 is DRAM-less (no built-in RAM chip on the SSD), it borrows 64 MB of your laptop's main RAM (`16384 × 4 KB`) for its address table.
- **`PME` (Power Management Event):** The exact hardware "wake-on-plug" signal! When a device reports `PME(D3hot+, D3cold+)`, it means the chip can sit powered down in deep `D3` sleep and instantly send a hardware wake ping to Linux the moment you plug in a cable or SD card.
- **`LTR1.2_Threshold`:** The minimum LTR wait-time (on your ports: `116,736 ns` = 116.7 µs) a device must advertise before the PCIe link is allowed to drop into `ASPM L1.2` deep sleep. If a device advertises `4,096 ns` (< `116,736 ns`), the link can never enter `L1.2`.

---

## Display, Graphics & Video Decode

- **`i915`:** The Linux kernel graphics driver currently running your integrated Intel Arc GPU.
- **`gt0` & `gt1` (GPU Tiles) & `RC6`:**
  - **`gt0`:** Render / 3D / desktop compositing graphics engine.
  - **`gt1`:** Dedicated **Media / Video Decode engine**.
  - **`RC6`:** GPU sleep state (`99.9%` RC6 = GPU is completely asleep; `0%` = busy).
- **`Display PSR` / `PSR2` (Panel Self Refresh 2):** Smart display power feature where, when nothing on screen is moving, the display panel holds the picture in its own built-in RAM so the Intel GPU can shut down the display link (and wakes instantly on the very next moving frame). `PSR2 Selective Update` / `selective fetch` only sends the tiny changed rectangle of the screen.
  - **`DEEP_SLEEP`:** The deepest PSR2 idle state — the display link is powered down while the screen holds your static desktop image.
  - **`Busy frontbuffer bits: 0x00000000`:** Confirms nothing is currently drawing to the screen, allowing PSR2 to sleep.
  - **`Panel Replay`:** A newer DisplayPort 2.0 alternative to PSR (not supported by this panel; PSR2 is used instead).
- **`VA-API` (Video Acceleration API):** Hardware-accelerated video decoding that offloads YouTube/video playback onto dedicated low-power silicon (`gt1`) instead of burning CPU cores.

---

## Platform, Fans & Interrupts

- **`EC` (Embedded Controller, `qc71_laptop`):** A separate low-level microcontroller on the motherboard that runs fan curves, battery management, keyboard backlight, and platform power profiles. On your Slimbook Executive 14: `EC=1` (Silent), `EC=2` (Balanced), `EC=3` (Performance).
  - **`PWM` (`pwm1`, `0–255`):** *Pulse Width Modulation* — the fan speed control signal (`0` = off, `255` = full blast; `63` ≈ 25% speed). `pwm1_enable = 2` means automatic EC fan control.
- **`tuned` / `tuned-ppd`:** Fedora's built-in power profile daemon connected to KDE Plasma's battery slider (`power-saver`, `balanced` / `balanced-battery`, `performance`).
- **`IRQ` (Interrupt Request):** A hardware signal ("tap on the shoulder") sent by a device (timer, GPU, Wi-Fi, touchpad, NVMe) to wake a CPU core to handle an event. Too many IRQs/sec prevent deep sleep.
- **`I2C` (Inter-Integrated Circuit):** A slow two-wire internal bus on the motherboard used for low-speed devices like your built-in touchpad (`UNIW0001:00` on `i2c_designware.1`) and RAM temperature sensors (`spd5118`).
- **`CNVi` (Connectivity Integration):** Intel's built-in Wi-Fi/Bluetooth architecture where parts of the Wi-Fi controller live directly inside the Intel chip (`00:14.3`) rather than on a standalone PCIe card.
- **`s2idle` / `S0ix` / `SLP_S0`:** Modern Standby (lid-closed sleep on modern laptops). Instead of cutting motherboard power completely (old S3 sleep), Linux freezes all software and lets the Intel chip drop into `PC10` and `S0ix` (`SLP_S0`). If any hardware block vetoes deep sleep, the laptop only *looks* asleep (`total_hw_sleep = 0`) and burns ~2–3 W overnight.
- **`LPIT` Counters (`low_power_idle_cpu_residency_us` / `low_power_idle_system_residency_us`):** Firmware stopwatches tracking cumulative microseconds spent in deep CPU (`PC10`) and whole-platform (`S0ix`) sleep since boot.
- **`SMI` (System Management Interrupt):** A hidden firmware/BIOS interrupt that briefly pauses all CPU cores (e.g., to handle an Embedded Controller or ACPI query). `turbostat` sums `SMI` across all 16 CPUs, so dividing by 16 gives true SMI events.
- **`/dev/shm`:** A RAM-backed filesystem in Linux. Staging live telemetry logs in `/dev/shm` during a run avoids periodic SSD writes that could wake the NVMe drive.
- **`MSR_PKG_CST_CONFIG_CONTROL`:** An Intel CPU hardware register set by the BIOS at boot that sets the deepest Package C-state allowed (`pkg-cstate-limit=8 (unlimited)` means the BIOS allows all the way down to `PC10`).
- **`MSR_PKGC3/6/8/10_IRTL` (Interrupt Response Time Limit):** Legacy Intel CPU registers storing wake-up latency thresholds for Package C3–C10. On your machine they read `0x00000000 (NOTvalid)` — either unused on Arrow Lake-H or left uninitialized by firmware.
- **`/dev/cpu_dma_latency`:** A Linux PM QoS interface where a process can request a maximum CPU wake-up latency (in microseconds). Reading `2000000000` (the default) means no process is blocking deep CPU sleep.
- **`warn_on_s0ix_failures`:** A kernel parameter on `intel_pmc_core` (`/sys/module/intel_pmc_core/parameters/warn_on_s0ix_failures`). When set to `Y`, Linux prints a diagnostic message in the kernel log (`dmesg` / `journalctl -k`) after waking from suspend explaining whether `PC10` or `SLP_S0` (`S0ix`) failed and which hardware blocks weren't ready.
- **`rtcwake -m freeze -s 90`:** Tells Linux to enter `s2idle` sleep (`freeze`) and automatically wake up 90 seconds later using the motherboard's Real-Time Clock (RTC) alarm, without you having to close the lid or press a button.
- **`_S0W` (ACPI S0 Device Wake State):** A tiny BIOS function in the ACPI tables (`DSDT`/`SSDT`) that tells Linux the deepest power state (`0 = D0`, `3 = D3hot`, `4 = D3cold`) a device is allowed to enter during Modern Standby (`s2idle`). If `_S0W` returns `0`, Linux leaves the device in full-power `D0` during sleep.
- **`RD3C` (Runtime D3cold BIOS flag):** A BIOS/ACPI variable seen in your `SSDT16` table that controls whether PCIe root ports (`RP06`, `RP11`) allow `D3cold` (`4`) or stay in `D0` (`0`).
- **`stmmac_libpci.c`:** The shared Linux `7.3.10` kernel helper used by your Ethernet driver (`dwmac-motorcomm`) for suspend/resume — where we found a missing `pci_set_power_state(pdev, PCI_D3hot)` call that leaves your Ethernet card in `D0` during sleep.
