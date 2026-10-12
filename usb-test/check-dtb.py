#!/usr/bin/env python3
"""Checks the compiled USB test DT. This is not dt-schema or a hardware test."""
import pathlib
import struct
import subprocess
import sys

VARIANTS = ('no-controller', 'no-smmu', 'no-clocks', 'no-phys', 'hsphy0',
            'no-icc', 'rpmh-only', 'no-rpmhpd', 'rsc-bare', 'no-rpmh-reg',
            'rsc-cc-only', 'rsc-bcm-only', 'rsc-bcm-noicc', 'usb-noicc', 'rsc-pd-only',
            'rsc-reg-only', 'usb-lean', 'usb-lean-nosmmu')
# Everything below no-controller in the derivation chain keeps the SMMU off.
NO_SMMU = ('no-smmu', 'no-clocks', 'no-phys', 'hsphy0', 'no-icc', 'rpmh-only',
           'no-rpmhpd', 'rsc-bare', 'no-rpmh-reg', 'rsc-cc-only',
           'rsc-bcm-only', 'rsc-bcm-noicc', 'rsc-pd-only', 'rsc-reg-only')
# Derived from no-phys, so both HS PHYs stay disabled.
NO_PHYS = ('no-phys', 'no-icc', 'rpmh-only', 'no-rpmhpd', 'rsc-bare',
           'no-rpmh-reg', 'rsc-cc-only', 'rsc-bcm-only', 'rsc-bcm-noicc',
           'rsc-pd-only', 'rsc-reg-only')
# Derived from rsc-bare: every RSC child off except the one being tested.
RSC_ONLY = {'rsc-cc-only': 'clock-controller', 'rsc-bcm-only': 'bcm-voter',
            'rsc-bcm-noicc': 'bcm-voter', 'rsc-pd-only': 'power-controller'}
# regulators-* are three nodes, so this one cannot use the single-child map.
RSC_REG_ONLY = 'rsc-reg-only'
# Variants where the interconnect providers are switched off entirely.
NO_ICC = ('no-icc', 'rsc-bcm-noicc', 'usb-noicc', 'usb-lean',
          'usb-lean-nosmmu')
RSC_CHILDREN = ('bcm-voter', 'clock-controller', 'power-controller',
                'regulators-0', 'regulators-1', 'regulators-2')
ICC_PROVIDERS = ('/interconnect-mc-virt', '/interconnect-camnoc-virt',
                 '/interconnect-qup-virt', '/soc/interconnect@1500000',
                 '/soc/interconnect@1620000', '/soc/interconnect@16e0000',
                 '/soc/interconnect@1700000', '/soc/interconnect@1720000',
                 '/soc/interconnect@1740000', '/soc/interconnect@9680000')
if len(sys.argv) not in (3, 4) or (len(sys.argv) == 4 and sys.argv[3] not in VARIANTS):
    sys.exit('usage: check-dtb.py DTB IORT.dat [' + '|'.join(VARIANTS) + ']')
blob, iort = sys.argv[1:3]
variant = sys.argv[3] if len(sys.argv) == 4 else 'usb'
no_controller = variant not in ('usb', 'usb-noicc', 'usb-lean',
                                'usb-lean-nosmmu')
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
if variant in NO_SMMU or variant == 'usb-lean-nosmmu':
    assert text(smmu, 'status') == 'disabled'
else:
    # An absent status means enabled; the extracted upstream node omits it.
    assert subprocess.run(['fdtget', '-t', 's', blob, smmu, 'status'],
                          capture_output=True).returncode != 0
if variant == 'usb-lean-nosmmu':
    # No IOMMU in the path at all: the controller must fall back to direct DMA
    # rather than waiting for a translator that is switched off.
    assert subprocess.run(['fdtget', '-t', 'x', blob, core, 'iommus'],
                          capture_output=True).returncode != 0
else:
    assert cells(core, 'iommus') == cells(smmu, 'phandle') + [0x60, 0]
assert cells(core, 'interrupts') == [0, 0x2ae - 32, 4]
assert cells(core, 'reg') == [0, 0xa400000, 0, 0x10000]
# Regression for dellboot2: DWC31 Gen1 forcing reads LLUCTL per SS port.
# The old 0xcd00 aperture maps no page containing offsets 0xd024/0xd0a4.
core_reg = cells(core, 'reg')
for port in range(2):
    assert 0xd024 + port * 0x80 + 4 <= core_reg[3], 'LLUCTL outside MMIO window'
wrapper_reg = cells(usb, 'reg')
assert core_reg[1] + core_reg[3] <= wrapper_reg[1], 'Core overlaps QSCRATCH'
assert text(usb, 'status') == ('disabled' if no_controller else 'okay')
for provider in ('/soc/clock-controller@100000', '/soc/rsc@18200000'):
    gcc_only = provider.endswith('clock-controller@100000')
    if variant == 'no-clocks' or (variant == 'rpmh-only' and gcc_only):
        assert text(provider, 'status') == 'disabled'
    else:
        assert subprocess.run(['fdtget', '-t', 's', blob, provider, 'status'],
                              capture_output=True).returncode != 0
# icc_sync_state() drops the firmware's boot-time NoC bandwidth once every
# provider has synced, and nothing here re-requests the display's share.
for provider in ICC_PROVIDERS:
    if variant in NO_ICC:
        assert text(provider, 'status') == 'disabled'
    else:
        assert subprocess.run(['fdtget', '-t', 's', blob, provider, 'status'],
                              capture_output=True).returncode != 0
# rpmhpd clamps to the top corner until sync_state re-aggregates it away.
rpmhpd = '/soc/rsc@18200000/power-controller'
gcc = '/soc/clock-controller@100000'
if (variant in ('no-rpmhpd', 'rsc-bare', 'usb-lean', 'usb-lean-nosmmu',
                RSC_REG_ONLY)
        or variant in RSC_ONLY):
    if variant == 'rsc-pd-only':
        assert text(rpmhpd, 'status') == 'okay'
    else:
        assert text(rpmhpd, 'status') == 'disabled'
    # GCC is rpmhpd's only consumer here; it must still probe without the link.
    if variant != 'rsc-pd-only':
        assert subprocess.run(['fdtget', '-t', 'x', blob, gcc, 'power-domains'],
                              capture_output=True).returncode != 0
elif variant != 'no-clocks':
    assert subprocess.run(['fdtget', '-t', 's', blob, rpmhpd, 'status'],
                          capture_output=True).returncode != 0
    assert len(cells(gcc, 'power-domains')) == 2

# The RSC node itself stays enabled in every variant except no-clocks; what
# differs is which of its children are allowed to probe.
for child in RSC_CHILDREN:
    node = '/soc/rsc@18200000/' + child
    off = (variant == 'rsc-bare'
           or (variant in ('usb-noicc', 'usb-lean', 'usb-lean-nosmmu')
               and child == 'bcm-voter')
           or (variant in ('usb-lean', 'usb-lean-nosmmu')
               and child == 'power-controller')
           or (variant == RSC_REG_ONLY and not child.startswith('regulators-'))
           or (variant in RSC_ONLY and child != RSC_ONLY[variant])
           or (variant == 'no-rpmh-reg' and child.startswith('regulators-'))
           or (variant == 'no-rpmhpd' and child == 'power-controller'))
    if off:
        assert text(node, 'status') == 'disabled', node
    elif variant in RSC_ONLY or variant == RSC_REG_ONLY:
        assert text(node, 'status') == 'okay', node
    else:
        assert subprocess.run(['fdtget', '-t', 's', blob, node, 'status'],
                              capture_output=True).returncode != 0, node
if variant != 'no-clocks':
    assert subprocess.run(['fdtget', '-t', 's', blob, '/soc/rsc@18200000',
                           'status'], capture_output=True).returncode != 0

if variant in ('usb-noicc', 'usb-lean', 'usb-lean-nosmmu'):
    # Interconnect is a bandwidth hint, not a functional dependency; without
    # these the controller must not sit waiting for a provider that is gone.
    for prop in ('interconnects', 'interconnect-names'):
        assert subprocess.run(['fdtget', '-t', 'x', blob, usb, prop],
                              capture_output=True).returncode != 0, prop
else:
    # Two paths, two endpoints each, three cells per endpoint.
    assert len(cells(usb, 'interconnects')) == 12

assert text(core, 'dr_mode') == 'host'
assert text(core, 'maximum-speed') == 'high-speed'
assert text(core, 'phy-names') == 'usb2-0 usb2-1'
assert len(cells(core, 'phys')) == 2
assert len(cells(usb, 'clocks')) == 12
assert cells('/timer', 'interrupts') == [1, 1, 4, 1, 2, 4, 1, 3, 4, 1, 0, 4]
assert cells('/interrupt-controller@17a00000', 'interrupts') == [1, 8, 4]

for suffix, rail, voltage in [('0', 'ldo12', 1800000), ('1', 'ldo3', 1200000),
                              ('2', 'ldo5', 880000), ('2', 'ldo9', 912000),
                              ('2', 'ldo16', 3072000)]:
    node = '/soc/rsc@18200000/regulators-' + suffix + '/' + rail
    assert cells(node, 'regulator-min-microvolt') == [voltage]
    assert cells(node, 'regulator-max-microvolt') == [voltage]
for addr in ('88e4000', '88e5000'):
    disabled = variant in NO_PHYS or (variant == 'hsphy0' and addr == '88e5000')
    assert text('/soc/phy@' + addr, 'status') == ('disabled' if disabled else 'okay')
for addr in ('88eb000', '88ec000'):
    assert text('/soc/phy@' + addr, 'status') == 'disabled'

# The PDC's first bank routes line N to SPI 480+N (GSI 512+N).
# Verify wrapper IRQs against the order used in the board DTS.
ints = cells(usb, 'interrupts-extended')
gic = cells('/interrupt-controller@17a00000', 'phandle')[0]
pdc = cells('/soc/interrupt-controller@b220000', 'phandle')[0]
assert ints[:8] == [gic, 0, 656, 4, gic, 0, 655, 4]
assert ints[8:] == [pdc, 59, 1, pdc, 46, 1, pdc, 71, 1, pdc, 68, 1,
                    pdc, 7, 4, pdc, 30, 4]
assert cells('/soc/interrupt-controller@b220000', 'qcom,pdc-ranges')[:3] == [0, 480, 94]
print('PASS: USB2-only resources, HS PHYs, supplies, IORT SMMU IRQs/SID and baseline timer/GIC'
      + (f' ({variant}).' if no_controller else '.'))
