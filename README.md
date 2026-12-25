# deepidle

Findings and fixes that let a modern Intel laptop on Linux reach its deepest idle and sleep states
(package C10 when awake, S0ix when asleep) **without** crippling performance: no turbo off, no frequency caps
on short bursts, no extra network or UI latency.

Researched and measured on a **Slimbook Executive 14** (`Executive-14-UC2`, Core Ultra 7 255H "Arrow Lake H",
BIOS N.1.17GOS11, Kingston NV3 NVMe, Motorcomm YT6801 Ethernet) running **Fedora 45 KDE**, kernel 7.3.
Measurement tool: [`powershock`](https://github.com/AsierLambarri/powershock).

| On battery | Stock | With deepidle |
|---|---|---|
| Sleep (lid closed), long real test | 2.8 W, 2.8 %/h, S0ix 0 % | **0.75 W, 0.8 %/h**, S0ix 99.9 % (8 h night: 22 % → 6 %) |
| Awake idle, screen off | package 4.6 W, PC10 0 % | **package 2.4 W, PC10 59 %** (laptop 2.5 W) |
| Power saver, short bursts (one core) | 1 830 MB/s | **3 400–4 100 MB/s**, same energy per task |
| Balanced, all cores | 25 900 MB/s | **44 700 MB/s** |

The full investigation, with every measurement: [`docs/findings/sleep-and-idle-investigation.md`](docs/findings/sleep-and-idle-investigation.md).

## Install

```sh
curl -fsSL https://github.com/AsierLambarri/deepidle/raw/main/install.sh | bash
```

To only see what would be installed on your machine, changing nothing:

```sh
curl -fsSL https://github.com/AsierLambarri/deepidle/raw/main/install.sh | DEEPIDLE_DRY_RUN=1 bash
```

Or from a clone: `./install.sh`. It asks for your password (sudo), detects each fix separately, prints the plan and
installs **only the fixes that were tested on matching hardware**; everything else is skipped with the reason.
`DEEPIDLE_ONLY="hpet ethernet"` or `DEEPIDLE_SKIP="modes wifi"` choose fixes. Re-running updates an install.

Then **restart**. The sleep fixes live in a separate boot entry, **"Fedora 45 (Linux x.y.z) · power fixes"**, which
becomes the default and follows kernel updates. The normal entries stay untouched (stock), so picking one of them in
the boot menu gives a boot without these fixes.

**Uninstall:** `curl -fsSL https://github.com/AsierLambarri/deepidle/raw/main/uninstall.sh | bash`, then restart.
**Do this before any BIOS update.**

## The fixes

| Fix | What it does | Installed when | Side effects |
|---|---|---|---|
| `table` | Loads a corrected copy of the SSD-slot ACPI table (BIOS bug: Storage D3 setting + an early `Return (Zero)`), so the SSD slot really powers off in sleep. Built from your own table ([`acpi/`](acpi/slimbook-executive-14-uc2/README.md)) | Slimbook Executive-14-UC2, BIOS N.1.17GOS11, table byte-identical to the known one, no Secure Boot lockdown | None measured. Uninstall before a BIOS update (a login warning appears if the BIOS changed) |
| `hpet` | At boot, stops the HPET counter that Linux doesn't use (it keeps a clock request alive and blocks S0ix) | Intel, HPET present but not used by Linux, no lockdown | None (Linux uses the TSC) |
| `ssd-ltr` | Tells the power controller to ignore the SSD's 4 µs wake-up request, so the chip can reach C10 at idle; re-applied after each wake | Tested SSD + platform pair: Kingston SNV3S500G on Arrow Lake H (`PMC1:SOUTHPORT_E`), no lockdown | The first disk access after deep idle is slower (reads p90 0.55 → 1.1 ms, synced writes p90 2 → 10 ms). No errors in safety tests |
| `ethernet` | The YT6801 driver has no power management, so the chip is switched off (removed from the PCI bus) on battery and during sleep, and back on with the charger. `deepidle-ethernet-switch` (or the "Ethernet on" launcher) switches it by hand, no password | Motorcomm YT6801 present | No Ethernet on battery unless switched on by hand |
| `modes` | Three tuned power modes behind the desktop power menu (table below) | tuned + tuned-ppd (Fedora), Intel CPU with intel_pstate | None: no idle waste in any mode |
| `wifi` | Wi-Fi power saving off | NetworkManager + Intel Wi-Fi (iwlwifi) | None measured (it saved nothing, and adds ~2 ms latency) |

`table`, `hpet`, `ssd-ltr` and `ethernet` act only when booted from the "· power fixes" entry, and need a
GRUB + BLS boot setup (Fedora-style). Nothing keeps running in the background: each is a one-shot task at boot,
at charger plug/unplug, or around sleep.

### Power modes

| Mode | Eagerness (EPP) | Slimbook mode | Power cap | Idle (battery, screen off) |
|---|---|---|---|---|
| Power saver (default) | 192 | Silent | 20 W | ~3.4 W |
| Balanced | 128 | Normal | 35 W | ~3.4 W |
| Performance | 64 | Turbo | firmware (48 W charger, ~39 W battery) | ~2.9 W |

All modes: turbo on, energy-performance bias 15. Two findings behind this: **EPB 0–6 makes this laptop hold back hard**
(about 40 % slower; Fedora's Balanced uses 6), and **EPP 0 alone wastes ~1.8 W at idle** (Fedora's Performance).
The Slimbook controller ignores custom power limits, so Turbo is the ceiling. Slimbook settings are skipped on other
laptops.

## Check

```sh
deepidle-boot status        # which fixes are enabled, table / HPET / SSD state
deepidle-ethernet status    # Ethernet on/off, charger
tuned-adm active            # current power mode
journalctl -b | grep deepidle
```

## Requirements and rules

- x86_64, systemd, python3. Secure Boot lockdown blocks `table`, `hpet` and `ssd-ltr` (they are skipped).
- **Before a BIOS update: uninstall.** Afterwards, the installer re-checks and skips `table` if the table changed.
- New SSD: `ssd-ltr` skips itself for an untested model.
- Upgrading from the first, hand-made install ("powershock" names): just run the installer, it replaces it.

## Adding hardware

Each fix has a detection function in [`lib/install-root.sh`](lib/install-root.sh). Add a machine only after measuring
it (the scripts in [`research/scripts/`](research/scripts) show how): for example a new `MODEL|PMC-entry` pair in
`KNOWN_SSD_LTR`, after an SSD safety test like §38 of the write-up.

## Layout

```
install.sh, uninstall.sh   entry points (curl | bash or local)
lib/                       detection, install, uninstall
payload/                   the installed files (scripts, services, rules, boot-entry plugin, tuned profiles)
acpi/                      the SSD-slot table fix and its patcher
docs/findings/             investigation write-up, audit notes, glossary, independent assessments
research/scripts/          measurement scripts used in the investigation (raw logs stay local, git-ignored)
```

## License

MIT. Use at your own risk: these fixes touch firmware tables, hardware registers and boot entries. Each one was
measured on the hardware listed above; the installer refuses the hardware-specific ones elsewhere.
