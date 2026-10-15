import struct
def fixup(x):
    x=bytearray(x)
    ofs,cnt=struct.unpack_from('<HH',x,4)
    usn=x[ofs:ofs+2]
    for i in range(1,cnt):
        p=i*512-2
        if x[p:p+2]!=usn: raise ValueError('fixup mismatch')
        x[p:p+2]=x[ofs+2*i:ofs+2*i+2]
    return bytes(x)
def runlist(x,off,vcn=0):
    rl=[];lcn=0
    while x[off]:
        h=x[off];ls=h&15;os_=h>>4
        ln=int.from_bytes(x[off+1:off+1+ls],'little')
        d=int.from_bytes(x[off+1+ls:off+1+ls+os_],'little',signed=True) if os_ else None
        if d is None: rl.append((vcn,None,ln))
        else: lcn+=d; rl.append((vcn,lcn,ln))
        vcn+=ln; off+=1+ls+os_
    return rl
def attrs(x):
    off=struct.unpack_from('<H',x,0x14)[0]
    while True:
        t,l=struct.unpack_from('<II',x,off)
        if t==0xffffffff: break
        nr=x[off+8];nl=x[off+9];no=struct.unpack_from('<H',x,off+10)[0]
        name=x[off+no:off+no+2*nl].decode('utf-16le')
        a=dict(type=t,nonres=nr,name=name,off=off,len=l)
        if nr:
            a['svcn'],a['evcn']=struct.unpack_from('<qq',x,off+16)
            ro=struct.unpack_from('<H',x,off+32)[0]
            a['alloc'],a['size'],a['init']=struct.unpack_from('<qqq',x,off+40)
            a['rl']=runlist(x,off+ro,a['svcn'])
        else:
            vl,vo=struct.unpack_from('<IH',x,off+16)
            a['value']=x[off+vo:off+vo+vl]
        yield a
        off+=l
def fname(a):
    v=a['value'];n=v[64];return v[66:66+2*n].decode('utf-16le')
