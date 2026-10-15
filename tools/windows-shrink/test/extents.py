import sys,struct
sys.path.insert(0,'.')
from ntfsrec import *
d=open(sys.argv[1],'rb').read(); bm=open(sys.argv[2],'rb').read()
n=len(d)//1024
inuse=lambda r:(bm[r>>3]>>(r&7))&1
ext=[]; stats={}
for r in range(n):
    if not inuse(r): continue
    x=d[r*1024:(r+1)*1024]
    try: x=fixup(x)
    except Exception: print('bad',r,file=sys.stderr); continue
    base=struct.unpack_from('<Q',x,0x20)[0]&0xffffffffffff
    owner=base if base else r
    for a in attrs(x):
        if not a['nonres']: continue
        t=a['type']
        if t==0x80 and not (owner<16 and owner not in (8,)):  # data of system files except $BadClus
            continue
        for v,l,c in a['rl']:
            if l is None: continue
            ext.append((l,c)); stats[t]=stats.get(t,0)+c
ext.sort()
m=[]
for l,c in ext:
    if m and l<=m[-1][0]+m[-1][1]+16:  # merge with small gaps
        m[-1][1]=max(m[-1][1],l+c-m[-1][0])
    else: m.append([l,c])
print('clusters by type',{hex(k):v for k,v in stats.items()},'merged extents',len(m),'clusters',sum(c for l,c in m),file=sys.stderr)
for l,c in m: print(l,c)
