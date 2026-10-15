import sys,hashlib; sys.path.insert(0,'.')
from vol import *
o=Vol(sys.argv[1]); n=Vol(sys.argv[2])
def collect(v):
    m={}
    for r,base,a in walk(v,v.mft()):
        if a['nonres']: m.setdefault((base,a['type'],a['name']),[]).extend(x for x in a['rl'])
    return m
mo=collect(o); mn=collect(n)
print('attr keys equal',set(mo)==set(mn))
diffc=0; diffdata=0
for k in mo:
    co=sum(c for v,l,c in mo[k] if l is not None); cn=sum(c for v,l,c in mn[k] if l is not None)
    if co!=cn:
        diffc+=1; print('alloc change',k,co,cn)
    # compare content of metadata attributes (non-$DATA, or system files) cluster by cluster by VCN
    if k[1]!=0x80 or k[0]<16:
        if k[0]==2: continue  # $LogFile is reset by ntfsresize
        def content(v,rl):
            h=hashlib.sha256()
            for vcn,l,c in sorted(rl):
                if l is None: h.update(b'hole%d'%c); continue
                v.f.seek(l*v.cs); h.update(v.f.read(c*v.cs))
            return h.digest()
        if k[0]==0: continue
        if k==(6,0x80,''): continue
        if content(o,mo[k])!=content(n,mn[k]): diffdata+=1; print('content differs',k)
print('alloc changes',diffc,'metadata content diffs',diffdata)
