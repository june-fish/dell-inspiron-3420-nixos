#!/usr/bin/env python3
"""Extract an explicit USB dependency subset from the target kernel's SC8180X DTS.

This is a build-time source slicer, not an ACPI-to-DT converter. Unselected SoC
peripherals and all other boards' memory carveouts are deliberately excluded.
The output is compiled by cpp/dtc to catch dangling dependencies.
"""
import pathlib
import re
import sys

soc = pathlib.Path(sys.argv[1]).read_text()
# 'typec': keep the Type-C USB controllers' SuperSpeed PHYs and OF graphs and
# both QMP combo PHYs (USB3 + DisplayPort), for the Type-C/DP alt-mode trees.
TYPEC = len(sys.argv) > 2 and sys.argv[2] == 'typec'
# Keep strings but remove comments before balanced-brace extraction.
soc = re.sub(r'/\*.*?\*/|//[^\n]*|"(?:\\.|[^"\\])*"',
             lambda m: m[0] if m[0].startswith('"') else '', soc, flags=re.S)


def node(label):
    matches = list(re.finditer(r'(?m)^\s*' + re.escape(label) + r':\s*[^\n{]+\{', soc))
    if len(matches) != 1:
        raise ValueError(f'Expected one node with label {label}, got {len(matches)}')
    start = matches[0].start()
    brace = soc.index('{', start)
    depth = 1
    end = brace + 1
    while depth:
        if soc[end] == '{':
            depth += 1
        elif soc[end] == '}':
            depth -= 1
        end += 1
    return soc[start:end] + ';\n'


def named_node(name):
    """A root-level node that has no label upstream (e.g. smp2p-lpass)."""
    matches = list(re.finditer(r'(?m)^\t' + re.escape(name) + r'\s*\{', soc))
    if len(matches) != 1:
        raise ValueError(f'Expected one root node named {name}, got {len(matches)}')
    start = matches[0].start()
    depth, end = 1, soc.index('{', start) + 1
    while depth:
        depth += {'{': 1, '}': -1}.get(soc[end], 0)
        end += 1
    return soc[start:end] + ';\n'


print('// Generated from target kernel sc8180x.dtsi; do not edit.')
if TYPEC:
    print('#include <dt-bindings/phy/phy-qcom-qmp.h>')
print('/ {')
# SMP2P link to the ADSP (adsp_smp2p_in/out, referenced by remoteproc_adsp).
# Enabled upstream; kept off unless a board file opts in.
_smp2p = named_node('smp2p-lpass')
_cut = _smp2p.index('{') + 1
print(_smp2p[:_cut] + '\nstatus = "disabled";\n' + _smp2p[_cut:])
print('clocks {')
for label in ('xo_board_clk', 'sleep_clk'):
    print(node(label))
print('};\nfirmware {')
print(node('scm'))
print('};\nreserved-memory { #address-cells = <2>; #size-cells = <2>; ranges;')
print(node('aop_cmd_db'))
# Zap shader carve-out; only the GPU board file references it.
print(node('gpu_mem'))
# SMEM (the GPU driver's UBWC lookup needs it); disabled unless a board opts in.
_smem = node('smem_mem')
_cut = _smem.index('{') + 1
print(_smem[:_cut] + '\nstatus = "disabled";\n' + _smem[_cut:])
print('};')
for label in ('mc_virt', 'camnoc_virt', 'qup_virt'):
    print(node(label))
print('soc { compatible = "simple-bus"; #address-cells = <2>; #size-cells = <2>; ranges; dma-ranges;')
for label in ('gcc', 'config_noc', 'system_noc', 'aggre1_noc', 'aggre2_noc',
              'compute_noc', 'mmss_noc', 'gem_noc', 'pdc', 'apps_smmu',
              'apps_rsc', 'usb_mp_hsphy0', 'usb_mp_hsphy1',
              'usb_mp_qmpphy0', 'usb_mp_qmpphy1', 'usb_mp',
              'usb_prim_hsphy', 'usb_sec_hsphy', 'usb_prim', 'usb_sec',
              'pcie2', 'pcie2_phy', 'tlmm', 'qupv3_id_0',
              'pcie0', 'pcie0_phy',
              'gpucc', 'adreno_smmu', 'gmu', 'gpu', 'tcsr_mutex',
              'cpufreq_hw', 'qupv3_id_2',
              'apss_shared', 'aoss_qmp', 'remoteproc_adsp', 'spmi_bus',
              'tsens0', 'tsens1', 'usb_sec_qmpphy') + (('usb_prim_qmpphy',) if TYPEC else ()):
    text = node(label)
    if label in ('tlmm', 'gpucc', 'adreno_smmu', 'gmu', 'tcsr_mutex', 'cpufreq_hw',
                 'apss_shared', 'aoss_qmp', 'spmi_bus', 'tsens0', 'tsens1'):
        # Enabled upstream by default. Keep them off unless a board file opts
        # in: TLMM needs this board's reserved GPIO ranges, and the GPU blocks
        # touch clocks, power domains and a second SMMU.
        cut = text.index('{') + 1
        text = text[:cut] + '\nstatus = "disabled";\n' + text[cut:]
    if label in ('usb_prim', 'usb_sec') and not TYPEC:
        # The Type-C controllers reference the QMP combo PHYs (SuperSpeed and
        # DisplayPort), which are not extracted. Slice them down to USB2 only:
        # one HS PHY, no SuperSpeed graph. They stay disabled unless a board
        # file enables them.
        text, n = re.subn(r'phys = <&(usb_\w+_hsphy)>,\s*<&usb_\w+_qmpphy [A-Z0-9_]+>;',
                          r'phys = <&\1>;', text)
        assert n == 1, label
        text, n = re.subn(r'phy-names = "usb2-phy", "usb3-phy";', 'phy-names = "usb2-phy";', text)
        assert n == 1, label
        start = text.index('ports {')
        depth, end = 1, text.index('{', start) + 1
        while depth:
            depth += {'{': 1, '}': -1}.get(text[end], 0)
            end += 1
        assert text[end] == ';', label
        text = text[:start] + text[end + 1:]
    if label == 'usb_sec_qmpphy' and not TYPEC:
        # Combo USB3/DP PHY: keep it USB-only. Drop the OF graph (orientation
        # and DisplayPort plumbing, whose endpoints are not extracted); the
        # PHY then runs in its default (normal) orientation.
        start = text.index('ports {')
        depth, end = 1, text.index('{', start) + 1
        while depth:
            depth += {'{': 1, '}': -1}.get(text[end], 0)
            end += 1
        assert text[end] == ';', label
        text = text[:start] + text[end + 1:]
        for prop in ('orientation-switch;', 'mode-switch;'):
            text = text.replace(prop, '')
    if label == 'apps_rsc':
        # Baseline has no cluster idle power domain, and this test never suspends.
        text = text.replace('power-domains = <&cluster_pd>;', '')
    print(text)
print('};\n};')
