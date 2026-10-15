import sys
img,ext,meta,first,bkbs,size=sys.argv[1:7]
f=open(img,'r+b')
f.truncate(int(size))
f.seek(0); f.write(open(first,'rb').read())
m=open(meta,'rb')
for line in open(ext):
    l,c=map(int,line.split())
    f.seek(l*4096); f.write(m.read(c*4096))
assert m.read(1)==b''
f.seek(int(size)-512); f.write(open(bkbs,'rb').read())
f.close()
