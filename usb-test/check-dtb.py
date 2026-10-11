#!/usr/bin/env python3
"""Checks the compiled USB test DT. This is not dt-schema or a hardware test."""
import pathlib
import struct
import subprocess
import sys

blob, iort = sys.argv[1:]
b = pathlib.Path(iort).read_bytes()


def cells(node, prop):
    value = subprocess.check_output(['fdtget', '-t', 'x', blob, node, prop], text=True)
    return [int(x, 16) for x in value.split()]


def text(node, prop):
    return subprocess.check_output(['fdtget', '-t', 's', blob, node, prop], text=True).strip()


smmu = '/soc/iommu@15000000'
usb = '/soc/usb@a4f8800'
core = usb + '/usb@a400000'
# This table's SMMUv2 node is at 0x30; assert layout rather than silently
# accepting a different table with different node order.
s = 0x30
assert b[s] == 3 and struct.unpack_from('<Q', b, s + 16)[0] == 0x15000000
count, offset = struct.unpack_from('<II', b, s + 44)
global_offset = struct.unpack_from('<I', b, s + 40)[0]
irq_pairs = [struct.unpack_from('<II', b, s + global_offset)]
irq_pairs += [struct.unpack_from('<II', b, s + offset + 8 * n) for n in range(count)]
expected = [v for irq, flags in irq_pairs for v in (0, irq - 32, 1 if flags & 1 else 4)]
assert cells(smmu, 'interrupts') == expected
assert cells(core, 'iommus') == cells(smmu, 'phandle') + [0x60, 0]
assert cells(core, 'interrupts') == [0, 0x2ae - 32, 4]
assert cells(core, 'reg') == [0, 0xa400000, 0, 0xcd00]
assert text(usb, 'status') == 'okay'
assert text(core, 'dr_mode') == 'host'
assert text(core, 'phy-names') == 'usb2-0 usb3-0 usb2-1 usb3-1'
assert len(cells(core, 'phys')) == 4
assert len(cells(usb, 'clocks')) == 12
assert cells('/timer', 'interrupts') == [1, 1, 4, 1, 2, 4, 1, 3, 4, 1, 0, 4]
assert cells('/interrupt-controller@17a00000', 'interrupts') == [1, 8, 4]

for suffix, rail, voltage in [('0', 'ldo12', 1800000), ('1', 'ldo3', 1200000),
                              ('2', 'ldo5', 880000), ('2', 'ldo9', 912000),
                              ('2', 'ldo16', 3072000)]:
    node = '/soc/rsc@18200000/regulators-' + suffix + '/' + rail
    assert cells(node, 'regulator-min-microvolt') == [voltage]
    assert cells(node, 'regulator-max-microvolt') == [voltage]
for addr in ('88e4000', '88e5000', '88eb000', '88ec000'):
    assert text('/soc/phy@' + addr, 'status') == 'okay'

# The PDC's first bank routes line N to SPI 480+N (GSI 512+N).
# Verify wrapper IRQs against the order used in the board DTS.
ints = cells(usb, 'interrupts-extended')
gic = cells('/interrupt-controller@17a00000', 'phandle')[0]
pdc = cells('/soc/interrupt-controller@b220000', 'phandle')[0]
assert ints[:8] == [gic, 0, 656, 4, gic, 0, 655, 4]
assert ints[8:] == [pdc, 59, 1, pdc, 46, 1, pdc, 71, 1, pdc, 68, 1,
                    pdc, 7, 4, pdc, 30, 4]
assert cells('/soc/interrupt-controller@b220000', 'qcom,pdc-ranges')[:3] == [0, 480, 94]
print('PASS: USB resources, PHYs, supplies, IORT SMMU IRQs/SID and baseline timer/GIC.')
