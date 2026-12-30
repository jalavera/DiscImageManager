# A TZX with every kind of block that makes sound, each holding a standard
# Spectrum block (header or data): read back from its sound, all must come back
# as standard blocks with a good checksum.
import struct,zlib,sys
def std_bytes(flag,payload):
    d=bytes([flag])+payload; x=0
    for b in d: x^=b
    return d+bytes([x])
H=std_bytes(0,b'\x03'+b'TESTFILE  '+struct.pack('<HHH',8,32768,32768))
D=std_bytes(255,bytes(range(8)))
def b10(data,pause=1000): return b'\x10'+struct.pack('<HH',pause,len(data))+data
# pulses of a standard block (T-states)
def pulses(data):
    n=8063 if data[0]<128 else 3223
    p=[2168]*n+[667,735]
    for byte in data:
        for k in range(7,-1,-1):
            v=1710 if (byte>>k)&1 else 855; p+=[v,v]
    return p
out=b'ZXTape!\x1a\x01\x14'
# 1) 0x12 + 0x13 + 0x14 + pause: the header
out+=b'\x12'+struct.pack('<HH',2168,8063)
out+=b'\x13\x02'+struct.pack('<HH',667,735)
out+=b'\x14'+struct.pack('<HHBH',855,1710,8,1000)+struct.pack('<I',len(H))[:3]+H
# 2) 0x15 direct recording of the data block (79 T per sample)
pl=pulses(D); tps=79; bits=[]; lvl=0
for d in pl:
    lvl^=1; bits+= [lvl]*max(1,round(d/tps))
nb=len(bits); by=bytearray((nb+7)//8)
for i,b in enumerate(bits):
    if b: by[i//8]|=0x80>>(i%8)
last=nb%8 or 8
out+=b'\x15'+struct.pack('<HHB',tps,1000,last)+struct.pack('<I',len(by))[:3]+bytes(by)
# 3) 0x18 CSW RLE of the header (rate 44100)
def csw(data,comp):
    rate=44100; rl=bytearray()
    for d in pulses(data):
        v=max(1,round(d*rate/3500000))
        if v<256: rl.append(v)
        else: rl+=b'\x00'+struct.pack('<I',v)
    body=bytes(rl) if comp==1 else zlib.compress(bytes(rl))
    blk=struct.pack('<H',1000)+struct.pack('<I',rate)[:3]+bytes([comp])+struct.pack('<I',len(pulses(data)))+body
    return b'\x18'+struct.pack('<I',len(blk))+blk
out+=csw(H,1)
# 4) 0x18 CSW Z-RLE of the data
out+=csw(D,2)
# 5) 0x19 generalised data: the header as pilot symbols + data symbols
sym_pilot=[(0,[2168]),(0,[667,735])]
npp=2
ptab=b''.join(bytes([f])+b''.join(struct.pack('<H',x) for x in (ps+[0]*(npp-len(ps)))) for f,ps in sym_pilot)
pstream=bytes([0])+struct.pack('<H',8063)+bytes([1])+struct.pack('<H',1)
npd=2
dtab=bytes([0])+struct.pack('<HH',855,855)+bytes([0])+struct.pack('<HH',1710,1710)
nbits=len(H)*8
dstream=H
body=struct.pack('<H',1000)+struct.pack('<I',2)+bytes([npp,2])+struct.pack('<I',nbits)+bytes([npd,2])+ptab+pstream+dtab+dstream
out+=b'\x19'+struct.pack('<I',len(body))+body
# 6) loop of 3 around a standard data block
out+=b'\x24'+struct.pack('<H',3)+b10(D)+b'\x25'
open(sys.argv[1],'wb').write(out)

