# SSD-slot sleep fix: Slimbook Executive 14 (Executive-14-UC2), BIOS N.1.17GOS11

**Problem (BIOS bug):** the BIOS copies its *Storage D3* setting (GNVS `STD3`) into `\_SB.PC00.RP11.RD3C` for the NVMe slot.
With `STD3 ≠ 2` it disables real runtime D3 (RTD3) in three methods, and `RP11.PXSX._S0W` also has an early `Return (Zero)`.
Result: the SSD slot never powers off, so the laptop never reaches S0ix during sleep. The BIOS menu has no Storage D3 option.

**Fix:** a corrected copy of the table (SSDT "ALASKA ArlH_Rvp", 30 221 bytes), loaded by the kernel's ACPI table upgrade
from an extra, uncompressed initrd (`kernel/firmware/acpi/ssdt16.aml`). The deepidle installer builds it from the
machine's own table with `make-ssdt16-v3.py` and loads it only in the "· power fixes" boot entry.

| Offset | Method | Original | Patched | Effect |
|---|---|---|---|---|
| 24 | header OEM revision | 0x1000 | 0x1003 | marks the override |
| 9 | header checksum | 0x13 | 0xF5 | valid table |
| 15993–15999 | RP11._S0W | `If (RD3C == 2)` `93 RD3C 0A 02` | `If (!(RD3C == 0))` `92 93 RD3C 00` | root port may go D3cold |
| 16290–16297 | RP11.GPRS | `If (RD3C != 2)` `92 93 RD3C 0A 02` | `If (RD3C == 0)` `93 RD3C 0B 00 00` | `PXP_._ON/_OFF` really run PON/POFF (PERST#, PSD3, clock, power GPIO) |
| 16856–16857 | RP11.PXSX._S0W | `Return (Zero)` `A4 00` | `Noop Noop` `A3 A3` | removes the early return |
| 16871–16879 | RP11.PXSX._S0W | `If (^^RD3C == 2)` | `If (!(^^RD3C == 0))` | SSD may go D3cold |

sha256: original `3616b694…c08968`, fixed `ba86cd7e…6260f1`. The patcher refuses any other input.

**Proof:** with this table + Ethernet off + HPET counter stopped, 20 s suspend-to-idle gave 91 % S0ix residency (S0i2.2 on both PMCs),
SSD and its root port in D3cold, no resume errors. After install: 84/90 s S0ix on battery, 81/90 s on the charger.
Details: `docs/findings/sleep-and-idle-investigation.md` §13–§15, §40.

**Requirements:** Secure Boot off / no kernel lockdown (the kernel refuses table upgrades under lockdown); exactly this BIOS.
**Before any BIOS update, uninstall deepidle** (a new BIOS has a different table; the installer then skips this fix).
**Proper fix:** Slimbook BIOS update (`STD3 = 2` for the NVMe slot, remove the `Return (Zero)`).
