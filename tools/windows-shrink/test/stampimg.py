import sys; sys.path.insert(0,'.')
from vol import *
v=Vol(sys.argv[1]); limit=int(sys.argv[2]); meta=set()
for line in open(sys.argv[3]):
    l,c=map(int,line.split()); meta.update(range(l,l+c))  # never overwrite real metadata
n=0;skip=0
for r,base,a in walk(v,v.mft()):
    if not a['nonres']: continue
    for vcn,lcn,c in a['rl']:
        if lcn is None: continue
        for i in range(c):
            L=lcn+i
            if L<limit: continue
            if L in meta: skip+=1; continue
            v.f.seek(L*v.cs); v.f.write(stamp(base,a,vcn+i)); n+=1
print('stamped',n,'skipped meta',skip)
