# powershock · Telemetry Run Comparison

| Metric | baseline-yt-30pct | baseline-yt-65pct | baseline-yt-100pct |
| --- | ---: | ---: | ---: |
| Duration (min) | 30.0 | 30.0 | 30.0 |
| Privileged (root) | yes | yes | yes |
| Tuned / EC / no_turbo | `balanced-battery` / `2` / `0` | `balanced-battery` / `2` / `0` | `balanced-battery` / `2` / `0` |
| Display Mode | `2880x1800@60.00` | `2880x1800@60.00` | `2880x1800@60.00` |
| **Backlight Mean (%)** | 30.0% | 65.0% | 100.0% |
| **Battery Discharge Mean (W)** | **12.25** | **13.31** | **14.70** |
| Battery Discharge Median (W) | 12.06 | 13.30 | 14.67 |
| Battery Coulomb Avg (W) | 12.30 | 14.09 | 15.80 |
| Est. Monitor Overhead | +56.6 mW (freq_2s/wall) | +56.6 mW (freq_2s/wall) | +56.6 mW (freq_2s/wall) |
| **Bias-Corrected Net Power (W)** | **12.20** | **13.25** | **14.64** |
| **Bias-Corrected Runtime (99.1 Wh)** | **8.12 h** | **7.48 h** | **6.77 h** |
| **Projected Runtime (99.1 Wh)** | **8.09 h** | **7.44 h** | **6.74 h** |
| Projected Runtime (Coulomb) | 8.05 h | 7.03 h | 6.27 h |
| RAPL Package Mean (W) | 5.39 | 5.35 | 5.43 |
| ↳ RAPL Core / CPU (W) | 1.18 | 1.14 | 1.12 |
| ↳ RAPL Uncore / iGPU (W) | 0.37 | 0.36 | 0.43 |
| ↳ turbostat GFXWatt (W) | 0.37 | 0.36 | 0.43 |
| **Rest-of-System (Bat − Pkg) (W)** | **6.86** | **7.96** | **9.27** |
| Package PC2 / PC3 (%) | 7.7 / 0.0 | 7.3 / 0.0 | 7.8 / 0.0 |
| Package PC6 (%) | 0.0% | 0.0% | 0.0% |
| **Package PC8+PC10 Deep Sleep (%)** | 0.0% | 0.0% | 0.0% |
| CPU Total Busy (%) | 2.3% | 2.1% | 2.0% |
| P-Cores Busy / MHz | 2.8% / 1521 | 2.7% / 1512 | 2.5% / 1543 |
| E-Cores Busy / MHz | 1.8% / 974 | 1.7% / 1001 | 1.5% / 1023 |
| LP E-Cores Busy / MHz | 2.4% / 853 | 2.3% / 850 | 2.2% / 867 |
| Interrupts / sec (proc/stat) | 3851 | 3608 | 3517 |
| GPU gt0 (Render) RC6 Sleep (%) | 79.3% | 79.8% | 78.8% |
| GPU gt1 (Media) RC6 Sleep (%) | 96.8% | 96.9% | 96.9% |
| GPU gt1 (Media) Freq (MHz) | 32 | 25 | 9 |
| Panel Self Refresh (PSR) Sleep (%) | 0.0% | 0.0% | 0.0% |
| Fan 1 Mean RPM (Active %) | 1399 (77%) | 1562 (84%) | 1705 (92%) |
| Package Temp Mean / Max (°C) | 43.4 / 47.0 | 44.4 / 48.0 | 45.1 / 48.0 |
| Ethernet PCIe Active (%) | 99.9% | 99.9% | 99.9% |
| SD Reader PCIe Active (%) | 99.9% | 99.9% | 99.9% |
| Wi-Fi RX / TX (KB/s) | 105.3 / 8.3 | 106.9 / 4.9 | 64.7 / 2.6 |

## Estimated Display Backlight Power Curve

- **From Total Battery W vs. Backlight %:** `+0.35 W` per +10% brightness (**`3.49 W`** full 0%→100% backlight swing; estimated 0%-backlight system floor: **`11.15 W`**)
- **From Rest-of-System W (excluding CPU/iGPU) vs. Backlight %:** `+0.34 W` per +10% brightness (**`3.44 W`** 0%→100% backlight swing; non-CPU/non-backlight platform floor: **`5.79 W`**)

## Per-Run Top Consumers & Diagnostics

### `baseline-yt-30pct`
- **Notes:** Stock balanced-battery, 60Hz, 30% brightness, Firefox, YouTube 1080p60, codec: <CODEC>
- **Top CPU:** `firefox` (16.6%), `Isolated Web Co` (15.1%), `kwin_wayland` (10.0%), `RDD Process` (3.0%), `powermon (self)` (2.9%)
- **Top IRQs:** `LOC:Local timer interrupts` (2895/s), `178:IR-PCI-MSI-0000:00:02.0 0-edge i915` (235/s), `IWI:IRQ work interrupts` (222/s), `35:IR-IO-APIC 35-fasteoi i2c_designware.1, idma64.1` (189/s)
- **Flag:** Low deep Package C-state residency (PC8+PC10 mean = 0.0%) — check PCIe ASPM/runtime PM blockers (e.g., Ethernet/SD reader).
- **Flag:** Ethernet controller (0000:2c:00.0 / dwmac-motorcomm) stayed active 99.9% of the run (control=on).
- **Flag:** SD card reader (0000:2d:00.0 / sdhci-pci) stayed active 99.9% of the run (control=on).
- **Flag:** Slimbook EC (qc71_laptop) was in Balanced mode (performance_mode=2), not Silent (1).
- **Flag:** Primary fan ran during 77.0% of samples (mean 1399 RPM).

### `baseline-yt-65pct`
- **Notes:** Stock balanced-battery, 60Hz, 65% brightness, Firefox, YouTube 1080p60, codec: <CODEC>
- **Top CPU:** `firefox` (16.7%), `Isolated Web Co` (14.8%), `kwin_wayland` (9.7%), `RDD Process` (2.9%), `powermon (self)` (2.7%)
- **Top IRQs:** `LOC:Local timer interrupts` (2714/s), `178:IR-PCI-MSI-0000:00:02.0 0-edge i915` (233/s), `IWI:IRQ work interrupts` (225/s), `35:IR-IO-APIC 35-fasteoi i2c_designware.1, idma64.1` (177/s)
- **Flag:** Low deep Package C-state residency (PC8+PC10 mean = 0.0%) — check PCIe ASPM/runtime PM blockers (e.g., Ethernet/SD reader).
- **Flag:** Ethernet controller (0000:2c:00.0 / dwmac-motorcomm) stayed active 99.9% of the run (control=on).
- **Flag:** SD card reader (0000:2d:00.0 / sdhci-pci) stayed active 99.9% of the run (control=on).
- **Flag:** Slimbook EC (qc71_laptop) was in Balanced mode (performance_mode=2), not Silent (1).
- **Flag:** Primary fan ran during 84.4% of samples (mean 1562 RPM).

### `baseline-yt-100pct`
- **Notes:** Stock balanced-battery, 60Hz, 100% brightness, no external devices, Firefox YouTube 1080p60
- **Top CPU:** `firefox` (15.9%), `Isolated Web Co` (15.1%), `kwin_wayland` (9.6%), `RDD Process` (3.0%), `powermon (self)` (2.8%)
- **Top IRQs:** `LOC:Local timer interrupts` (2712/s), `178:IR-PCI-MSI-0000:00:02.0 0-edge i915` (269/s), `IWI:IRQ work interrupts` (260/s), `CAL:Function call interrupts` (116/s)
- **Flag:** Low deep Package C-state residency (PC8+PC10 mean = 0.0%) — check PCIe ASPM/runtime PM blockers (e.g., Ethernet/SD reader).
- **Flag:** Ethernet controller (0000:2c:00.0 / dwmac-motorcomm) stayed active 99.9% of the run (control=on).
- **Flag:** SD card reader (0000:2d:00.0 / sdhci-pci) stayed active 99.9% of the run (control=on).
- **Flag:** Slimbook EC (qc71_laptop) was in Balanced mode (performance_mode=2), not Silent (1).
- **Flag:** Primary fan ran during 91.8% of samples (mean 1705 RPM).

