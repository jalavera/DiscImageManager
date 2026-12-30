#!/usr/bin/env python3
# A Commodore program with every byte in a string and after REM, to compare the
# text DIM saves with petcat's. Usage: cbmbytes.py <out.prg>
# Left out: $64 after REM, and 7.0's $CE and $FE after REM (petcat runs on into
# the next line there)
import sys
lines=[(b,bytes([0x99,0x22,b,0x22])) for b in range(1,256) if b!=34]
lines+=[(1000+b,bytes([0x8f,b])) for b in range(1,256) if b not in (0x64,0xce,0xfe)]
lines.append((2000,bytes([0x99,0x22,0x41,0x41,0x41,0x20,0x20,0x20,0x20,0x20,0x93,0x93,
    0x11,0x11,0x11,0xC1,0xC1,0xC1,0x2A,0x2A,0x2A,0x60,0x60,0x22,0x3A,0x8F,0x22,0xC1,0x41])))
out=bytearray([1,8]); a=0x0801
for n,c in lines:
    l=bytes([n&255,n>>8])+c+b'\0'; a+=2+len(l); out+=bytes([a&255,a>>8])+l
open(sys.argv[1],'wb').write(out+b'\0\0')
