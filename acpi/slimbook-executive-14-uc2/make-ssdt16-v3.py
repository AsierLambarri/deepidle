#!/usr/bin/env python3
"""Build the corrected SSD-slot ACPI table (SSDT "ALASKA ArlH_Rvp", fix v3) for the Slimbook Executive 14
(board Executive-14-UC2, BIOS N.1.17GOS11) from this machine's own table, and pack it as an uncompressed
early-initrd cpio for the kernel's ACPI table upgrade (kernel/firmware/acpi/ssdt16.aml).

  make-ssdt16-v3.py OUT.cpio              read the live tables in /sys/firmware/acpi/tables (root)
  make-ssdt16-v3.py OUT.cpio --from FILE  use a saved copy of the table
  make-ssdt16-v3.py --check               only say whether this machine has the expected table (exit 0 = yes)

Refuses unless the input is byte-identical to the known original (or already the v3 result), so it can
never produce a table for another BIOS. What the edits do: README.md next to this file.
"""
import glob, hashlib, struct, sys

ORIG_SHA = '3616b694014b8c2975872e7cde769baf2826d3cccb390c7a37b34c3636c08968'
V3_SHA = 'ba86cd7eac6737ffdc59a8b4c07a04e27d2546950d6e8c80d0db25dd806260f1'
EDITS = [  # (offset, original bytes, patched bytes)
    (24, '00', '03'),                                   # OEM revision 0x1000 -> 0x1003 (marks the override)
    (15993, '93524433430a02', '92935244334300'),        # RP11._S0W:      If (RD3C == 2)     -> If (!(RD3C == 0))
    (16290, '9293524433430a02', '93524433430b0000'),    # RP11.GPRS:      If (RD3C != 2)     -> If (RD3C == 0)
    (16856, 'a400', 'a3a3'),                            # RP11.PXSX._S0W: Return (Zero)      -> Noop Noop (BIOS bug)
    (16871, '935e', '9293'),                            # RP11.PXSX._S0W: If (^^RD3C == 2)   -> If (!(^^RD3C == 0))
    (16874, '524433430a02', '5e5244334300'),
]
sha = lambda b: hashlib.sha256(b).hexdigest()


def patch(orig):
    if sha(orig) == V3_SHA:
        return orig
    if sha(orig) != ORIG_SHA:
        raise SystemExit('input is not the known original table: refusing')
    b = bytearray(orig)
    for off, old, new in EDITS:
        old, new = bytes.fromhex(old), bytes.fromhex(new)
        if b[off:off + len(old)] != old:
            raise SystemExit(f'unexpected bytes at {off}: refusing')
        b[off:off + len(new)] = new
    b[9] = 0
    b[9] = (-sum(b)) & 0xFF                             # ACPI checksum: all bytes sum to 0
    if sha(b) != V3_SHA:
        raise SystemExit('result does not match the tested v3 table: refusing')
    return bytes(b)


def live_table():
    for f in sorted(glob.glob('/sys/firmware/acpi/tables/SSDT*')):
        data = open(f, 'rb').read()
        if sha(data) in (ORIG_SHA, V3_SHA):
            return data
    return None


def cpio_newc(entries):
    """entries: list of (path, data or None for a directory). Deterministic (mtime 0, root:root)."""
    out = bytearray()
    def add(name, mode, data, ino):
        n = name.encode() + b'\0'
        fields = [ino, mode, 0, 0, 2 if data is None else 1, 0, len(data or b''), 0, 0, 0, 0, len(n), 0]
        out.extend(b'070701' + b''.join(b'%08X' % v for v in fields) + n)
        out.extend(b'\0' * (-len(out) % 4))
        if data:
            out.extend(data)
            out.extend(b'\0' * (-len(out) % 4))
    for i, (name, data) in enumerate(entries, 1):
        add(name, 0o040755 if data is None else 0o100644, data, i)
    add('TRAILER!!!', 0, b'', 0)
    out.extend(b'\0' * (-len(out) % 512))
    return bytes(out)


def main(argv):
    if argv[1:2] == ['--check']:
        return 0 if live_table() else 1
    if len(argv) not in (2, 4) or (len(argv) == 4 and argv[2] != '--from'):
        print(__doc__.strip()); return 2
    src = open(argv[3], 'rb').read() if len(argv) == 4 else live_table()
    if src is None:
        raise SystemExit('the expected table was not found on this machine: refusing')
    table = patch(src)
    open(argv[1], 'wb').write(cpio_newc([('kernel', None), ('kernel/firmware', None), ('kernel/firmware/acpi', None),
                                         ('kernel/firmware/acpi/ssdt16.aml', table)]))
    print(f'wrote {argv[1]} (table sha256 {sha(table)[:12]}...)')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
