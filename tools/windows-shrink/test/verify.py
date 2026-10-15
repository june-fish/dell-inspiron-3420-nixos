import sys; sys.path.insert(0,'.')
from vol import *
v=Vol(sys.argv[1]); limit=int(sys.argv[2]); meta=set()
print('volume clusters',v.nclusters,'mft lcn',v.mftlcn,'mft runs',v.mftrl)
d=v.mft(); used={}; errs=0; stamps_ok=0; stamps_bad=0; names=0
for r,base,a in walk(v,d):
    if a['type']==0x30: names+=1
    if not a['nonres']: continue
    for vcn,lcn,c in a['rl']:
        if lcn is None: continue
        if lcn+c>v.nclusters: print('RUN BEYOND END rec',r,hex(a['type']),lcn,c); errs+=1
        for i in range(c):
            L=lcn+i
            if L in used: print('DOUBLE ALLOC',L,used[L],r); errs+=1
            used[L]=r
# bitmap check
for r,base,a in walk(v,d):
    if r==6 and a['type']==0x80 and a['nonres']: bm=v.read_rl(a['rl'],a['init'])
mism=0
for L in range(v.nclusters):
    bit=(bm[L>>3]>>(L&7))&1
    if bit!=(L in used): mism+=1
print('in-use records',sum(v.inuse(r) for r in range(v.nrec)),'filenames',names,'allocated clusters',len(used),'bitmap mismatches',mism,'errors',errs)
import pickle; pickle.dump(used,open(sys.argv[3],'wb')) if len(sys.argv)>3 else None
