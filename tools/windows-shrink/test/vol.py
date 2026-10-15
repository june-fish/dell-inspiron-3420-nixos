import struct,sys,hashlib
sys.path.insert(0,'.')
from ntfsrec import *
class Vol:
    def __init__(s,path):
        s.f=open(path,'r+b'); b=s.f.read(512); s.bs=b
        s.spc=b[0xd]; s.cs=4096; assert s.spc*512==s.cs
        s.total=struct.unpack_from('<q',b,0x28)[0]; s.nclusters=s.total//s.spc
        s.mftlcn=struct.unpack_from('<q',b,0x30)[0]
        s.f.seek(s.mftlcn*s.cs); r0=fixup(s.f.read(1024))
        for a in attrs(r0):
            if a['type']==0x80: s.mftrl=a['rl']; s.mftsize=a['init']
            if a['type']==0xb0: s.bmrl=a['rl']; s.bmsize=a['init']
        s.nrec=s.mftsize//1024
        s.mftbm=s.read_rl(s.bmrl,s.bmsize)
    def read_rl(s,rl,size):
        out=bytearray()
        for v,l,c in rl:
            if l is None: out+=bytes(c*s.cs)
            else: s.f.seek(l*s.cs); out+=s.f.read(c*s.cs)
        return bytes(out[:size])
    def mft(s):
        return s.read_rl(s.mftrl,s.mftsize)
    def inuse(s,r): return (s.mftbm[r>>3]>>(r&7))&1
def walk(v,mftdata):
    """yield (rec, base, attr) for in-use records"""
    for r in range(v.nrec):
        if not v.inuse(r): continue
        x=fixup(mftdata[r*1024:(r+1)*1024])
        base=struct.unpack_from('<Q',x,0x20)[0]&0xffffffffffff
        for a in attrs(x): yield r,(base or r),a
def stamp(base,a,vcn):
    return hashlib.sha256(b'%d/%x/%s/%d'%(base,a['type'],a['name'].encode(),vcn)).digest()
