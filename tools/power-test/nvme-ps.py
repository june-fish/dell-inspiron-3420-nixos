# nvme-ps.py : run ON the laptop as root (python3 nvme-ps.py). Read-only NVMe
# admin queries: power state table, APST table, last host-set power state.
# 2026-12-11: Micron 2450, APST on, ps3 (70 mW) after 100 ms, ps4 (5 mW) after 2 s.
import fcntl, struct, ctypes, os
NVME_IOCTL_ADMIN_CMD = 0xC0484E41
def admin(fd, opcode, nsid=0, cdw10=0, cdw11=0, length=0):
    buf = ctypes.create_string_buffer(length) if length else None
    addr = ctypes.addressof(buf) if buf else 0
    cmd = struct.pack('<BBHIIIQQIIIIIIIIII', opcode, 0, 0, nsid, 0, 0, 0, addr, 0, length, cdw10, cdw11, 0, 0, 0, 0, 0, 0)
    b = bytearray(cmd)
    fcntl.ioctl(fd, NVME_IOCTL_ADMIN_CMD, b)
    result = struct.unpack_from('<I', b, 68)[0]
    return (buf.raw if buf else b''), result
fd = os.open('/dev/nvme0', os.O_RDONLY)
idc, _ = admin(fd, 0x06, cdw10=1, length=4096)
npss = idc[263]; apsta = idc[265]
print('model', idc[24:64].decode().strip(), 'npss', npss, 'apsta', apsta)
for i in range(npss + 1):
    d = idc[2048 + 32*i: 2048 + 32*(i+1)]
    mp, _, flags, enlat, exlat = struct.unpack_from('<HBBII', d, 0)
    idlp = struct.unpack_from('<H', d, 16)[0]; ips = d[18] >> 6
    scale = 0.0001 if flags & 1 else 0.01
    print('ps%d max %.4f W %s enlat %d us exlat %d us idle %.4f W' % (i, mp*scale, 'non-operational' if flags & 2 else 'operational', enlat, exlat, idlp*(0.0001 if ips == 1 else 0.01 if ips == 2 else 0)))
tbl, res = admin(fd, 0x0a, cdw10=0x0c, length=256)
print('APST enabled:', res & 1)
for i in range(npss + 1):
    e = struct.unpack_from('<Q', tbl, 8*i)[0]
    print('  from ps%d: after %d ms idle -> ps%d' % (i, (e >> 8) & 0xffffff, (e >> 3) & 0x1f))
_, res = admin(fd, 0x0a, cdw10=0x02)
print('current power state: ps%d' % (res & 0x1f))
