#!/usr/bin/env python3
"""Generate the Dell SMMU interrupt override (dell-smmu-irqs.dtsi) from the
machine's binary IORT.

Firmware reports 128 context IRQs, with different order/flags from upstream
SC8180X. Preserve them rather than copying another board's interrupt array.

The IORT itself is the firmware's and is not in this repository; only the
interrupt list generated from it is. To regenerate: copy the table off the
laptop (tools/acpidump, /sys/kernel/debug/acpidump/IORT), then
    python3 usb-test/iort-irqs.py IORT.dat > usb-test/dell-smmu-irqs.dtsi
"""
import pathlib
import struct
import sys

b = pathlib.Path(sys.argv[1]).read_bytes()
assert b[:4] == b'IORT' and len(b) == struct.unpack_from('<I', b, 4)[0]
assert sum(b) % 256 == 0, 'IORT checksum failed'


def u32(o):
    return struct.unpack_from('<I', b, o)[0]


def u64(o):
    return struct.unpack_from('<Q', b, o)[0]


nodes = {}
o = u32(40)
for _ in range(u32(36)):
    size = struct.unpack_from('<H', b, o + 1)[0]
    assert size >= 16 and o + size <= len(b)
    nodes[o] = b[o]
    o += size

usb = [o for o, kind in nodes.items() if kind == 1 and
       b[o + 29:].split(b'\0', 1)[0] == b'\\_SB.USB2']
assert len(usb) == 1
usb = usb[0]
assert u32(usb + 8) == 1
mapping = usb + u32(usb + 12)
assert u32(mapping + 8) == 0x60 and u32(mapping + 4) == 0
smmu = u32(mapping + 12)
assert nodes[smmu] == 3
assert u64(smmu + 16) == 0x15000000 and u64(smmu + 24) == 0x100000
assert u32(smmu + 36) & 2 == 0, 'Unexpected coherent walks'
count, offset = u32(smmu + 44), u32(smmu + 48)
assert count == 128
irq, flags = struct.unpack_from('<II', b, smmu + u32(smmu + 40))
interrupts = [(irq, flags)]
interrupts += [struct.unpack_from('<II', b, smmu + offset + 8 * i) for i in range(count)]
assert all(32 <= irq < 1020 and flags in (0, 1) for irq, flags in interrupts)
print('// Generated from Dell IORT.dat. IORT flag bit 0: edge (1) vs level (0).')
print('&apps_smmu {\n\tinterrupts =')
for i, (irq, flags) in enumerate(interrupts):
    print(f'\t\t<GIC_SPI {irq - 32} IRQ_TYPE_{"EDGE_RISING" if flags else "LEVEL_HIGH"}>' +
          (';' if i == len(interrupts) - 1 else ','))
print('};')
