#!/usr/bin/env bash
# mk-spk-variant.sh IN.dtb OUT.dtb : the installed tree (codec stage) with the
# codec's SoundWire master enabled and the two WSA8815 added, for a one-shot
# boot with boot-variant.sh on a system whose own tree does not have them yet.
set -euo pipefail
in=$1 out=$2
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
dtc -q -I dtb -O dts -o "$t/a.dts" "$in"
python3 -I - "$t/a.dts" "$t/b.dts" <<'PY'
import re, sys
s = open(sys.argv[1]).read()
used = {int(x, 16) for x in re.findall(r'phandle = <(0x[0-9a-f]+)>', s)}
free = [p for p in range(0xa0, 0x200) if p not in used][:4]
gpio, swm, left, right = (hex(p) for p in free)
def rep(old, new):
    global s
    assert s.count(old) == 1, old
    s = s.replace(old, new)
m = re.search(r'(\t+)compatible = "qcom,wcd9340-gpio";\n', s)
rep(m.group(0), m.group(0) + m.group(1) + 'phandle = <%s>;\n' % gpio)
m = re.search(r'soundwire@c85 \{.*?\n(\t+)status = "disabled";\n', s, re.S)
ind = m.group(1)
spk = lambda uid, line, name, ph: (
    '\n%sspeaker@0,%d {\n' % (ind, uid) +
    ''.join('%s\t%s\n' % (ind, l) for l in (
        'compatible = "sdw10217211000";', 'reg = <0x00 0x%02x>;' % uid,
        'powerdown-gpios = <%s 0x%02x 0x01>;' % (gpio, line),
        '#thermal-sensor-cells = <0x00>;', 'sound-name-prefix = "%s";' % name,
        '#sound-dai-cells = <0x00>;', 'phandle = <%s>;' % ph)) + '%s};\n' % ind)
body = m.group(0).replace('status = "disabled";', 'status = "okay";\n%sphandle = <%s>;' % (ind, swm))
rep(m.group(0), body + spk(3, 2, 'SpkrLeft', left) + spk(4, 1, 'SpkrRight', right))
rep('"DMIC3", "MIC BIAS3";', '"DMIC3", "MIC BIAS3", "SpkrLeft IN", "SPK1 OUT", "SpkrRight IN", "SPK2 OUT";')
m = re.search(r'link-name = "SLIM Playback";.*?codec \{\n\t+sound-dai = <(0x[0-9a-f]+ 0x00)>;', s, re.S)
rep(m.group(0), m.group(0).replace('<%s>' % m.group(1), '<%s>, <%s>, <%s 0x00>, <%s>' % (left, right, swm, m.group(1))))
open(sys.argv[2], 'w').write(s)
PY
dtc -q -I dts -O dtb -o "$out" "$t/b.dts"
