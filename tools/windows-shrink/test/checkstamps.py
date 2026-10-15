import sys; sys.path.insert(0,'.')
from vol import *
# for every attribute VCN whose ORIGINAL lcn was >= limit (stamped), the new location must carry the stamp
o=Vol(sys.argv[1]); n=Vol(sys.argv[2]); limit=int(sys.argv[3]); meta=set()
for line in open(sys.argv[4]):
    l,c=map(int,line.split()); meta.update(range(l,l+c))
want={}
for r,base,a in walk(o,o.mft()):
    if not a['nonres']: continue
    for vcn,lcn,c in a['rl']:
        if lcn is None: continue
        for i in range(c):
            if lcn+i>=limit and lcn+i not in meta: want[(base,a['type'],a['name'],vcn+i)]=1
ok=bad=0
for r,base,a in walk(n,n.mft()):
    if not a['nonres']: continue
    for vcn,lcn,c in a['rl']:
        if lcn is None: continue
        for i in range(c):
            k=(base,a['type'],a['name'],vcn+i)
            if k in want:
                n.f.seek((lcn+i)*n.cs)
                if n.f.read(32)==stamp(base,a,vcn+i): ok+=1
                else: bad+=1
                del want[k]
print('stamps ok',ok,'bad',bad,'missing (attr vcn vanished)',len(want))
