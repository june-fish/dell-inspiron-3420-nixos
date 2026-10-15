#!/usr/bin/env python3
"""Slice the display nodes out of the target kernel's sc8180x.dtsi.

Companion of ../generate-soc.py, kept separate so that usb-soc.dtsi (and with
it every existing tree) stays byte-for-byte unchanged: only the display board
files include the output of this script (display-soc.dtsi).

Extracted: dispcc, edp_phy, mdss (with mdss_mdp and mdss_edp inside).
Removed from mdss because this board has no use for them and because they
reference nodes the slicer does not extract (usb_prim_qmpphy, usb_sec_qmpphy):
  mdss_dp0, mdss_dp1          DisplayPort over the Type-C combo PHYs
  mdss_dsi0/1, mdss_dsi0/1_phy  no DSI panel (GPU0._ROM: InterfaceType 18 = eDP)
  DPU ports 0, 1, 2, 4        the of-graph links to the above
Removed from dispcc: clocks and clock-names. Upstream lists eleven parents,
six of them outputs of the DSI and Type-C combo PHYs that are not extracted;
the board file supplies the list it can satisfy (the driver looks parents up
by name).
Everything is emitted status = "disabled"; the board file opts in.
Nothing else is rewritten here: power domains, iommus, interconnects and OPP
tables are overridden in the board file, where each change carries its reason.
"""
import pathlib
import re
import sys

soc = pathlib.Path(sys.argv[1]).read_text()
soc = re.sub(r'/\*.*?\*/|//[^\n]*|"(?:\\.|[^"\\])*"',
             lambda m: m[0] if m[0].startswith('"') else '', soc, flags=re.S)


def span(text, pattern):
    """(start, end) of the one node whose header matches pattern, incl. '};'."""
    matches = list(re.finditer(pattern, text, flags=re.M))
    if len(matches) != 1:
        raise ValueError(f'Expected one match for {pattern!r}, got {len(matches)}')
    start = matches[0].start()
    depth, end = 1, text.index('{', start) + 1
    while depth:
        depth += {'{': 1, '}': -1}.get(text[end], 0)
        end += 1
    assert text[end] == ';', pattern
    return start, end + 1


def node(label):
    start, end = span(soc, r'^\s*' + re.escape(label) + r':\s*[^\n{]+\{')
    return soc[start:end] + '\n'


def drop(text, pattern):
    start, end = span(text, pattern)
    return text[:start] + text[end:]


def disabled(text):
    cut = text.index('{') + 1
    return text[:cut] + '\nstatus = "disabled";\n' + text[cut:]


mdss = node('mdss')
# 'typec': keep the two DisplayPort controllers (Type-C alt mode) and their
# DPU interfaces (INTF_0, INTF_4); DSI stays out.
TYPEC = len(sys.argv) > 2 and sys.argv[2] == 'typec'
for label in (() if TYPEC else ('mdss_dp0', 'mdss_dp1')) + ('mdss_dsi0', 'mdss_dsi0_phy',
              'mdss_dsi1', 'mdss_dsi1_phy'):
    mdss = drop(mdss, r'^\s*' + label + r':\s*[^\n{]+\{')
for port in ((1, 2) if TYPEC else (0, 1, 2, 4)):
    # Only the DPU has these port numbers once the DP/DSI nodes are gone
    # (mdss_edp has port@0 and port@1, so take the DPU's by endpoint label).
    start, end = span(mdss, r'^\s*port@%d\s*\{\s*reg = <%d>;\s*dpu_intf%d_out:' % (port, port, port))
    mdss = mdss[:start] + mdss[end:]
assert (TYPEC or 'qmpphy' not in mdss) and 'dsi' not in mdss, 'unexpected reference left in mdss'
assert 'status = "disabled"' in mdss.split('mdss_mdp:')[0], 'mdss is expected to be disabled upstream'
assert mdss.count('dpu_intf') == (6 if TYPEC else 2) and 'dpu_intf5_out' in mdss

print('// Generated from target kernel sc8180x.dtsi by display/generate-display-soc.py; do not edit.')
print('/ {\nsoc {')
print(mdss)
print(disabled(node('edp_phy')))
dispcc = node('dispcc')
dispcc, n = re.subn(r'\n\s*clocks = <[^;]*;', '', dispcc)
assert n == 1
dispcc, n = re.subn(r'\n\s*clock-names = "[^;]*;', '', dispcc)
assert n == 1
assert 'phy' not in dispcc, 'unexpected PHY reference left in dispcc'
print(disabled(dispcc))
print('};\n};')
