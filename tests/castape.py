#!/usr/bin/env python3
"""MSX and Dragon/CoCo .cas tapes, written and read independently of DIM.

  castape.py make-msx <out.cas> <dir>      a tape with BASIC, binary, ASCII and a custom block
  castape.py make-dragon <out.cas> <dir>   a tape with BASIC, machine code and data
  castape.py list <tape>                   name kind length md5, one per file (as stored on tape)
The files that went on are also written to <dir>, as they are on the tape."""
import sys, os, hashlib

MARK = bytes([0x1F, 0xA6, 0xDE, 0xBA, 0xCC, 0x13, 0x7D, 0x74])

def msx_block(out, data, pad=0):
    while len(out) % 8: out.append(pad)
    out += MARK + data

def msx_basic():
    # 10 PRINT "HELLO" / 20 GOTO 10, tokenised, at &H8001
    lines = [(10, b'\x91 "HELLO"'), (20, b'\x89 \x0e\x0a\x00')]
    prog, addr = b'', 0x8001
    for num, body in lines:
        line = num.to_bytes(2, 'little') + body + b'\x00'
        addr += 2 + len(line)
        prog += addr.to_bytes(2, 'little') + line
    return prog + b'\x00\x00'

def make_msx(path, d):
    out = bytearray()
    basic = msx_basic()
    msx_block(out, b'\xd3' * 10 + b'HELLO ')
    msx_block(out, basic + b'\x00' * 7)                 # padding after the program, as tapes have
    code = os.urandom(1000); start, exec_ = 0xC000, 0xC010
    msx_block(out, b'\xd0' * 10 + b'GAME  ')
    msx_block(out, start.to_bytes(2, 'little') + (start + len(code) - 1).to_bytes(2, 'little')
              + exec_.to_bytes(2, 'little') + code)
    text = (b'10 REM an ASCII listing\r\n' * 30)[:700]
    msx_block(out, b'\xea' * 10 + b'LIST  ')
    for i in range(0, len(text) + 1, 256):
        chunk = text[i:i + 256]
        msx_block(out, chunk + b'\x1a' * (256 - len(chunk)), 0x1a)
    custom = os.urandom(300)
    msx_block(out, custom)
    open(path, 'wb').write(out)
    open(d + '/HELLO', 'wb').write(b'\xff' + basic)
    open(d + '/GAME', 'wb').write(b'\xfe' + start.to_bytes(2, 'little') + (start + len(code) - 1).to_bytes(2, 'little')
                                  + exec_.to_bytes(2, 'little') + code)
    open(d + '/LIST', 'wb').write(text)
    open(d + '/custom', 'wb').write(custom)

def dg_block(out, t, data, leader):
    out += b'\x55' * leader + bytes([0x3C, t, len(data)]) + data
    out.append((t + len(data) + sum(data)) & 0xFF)
    out.append(0x55)

def dg_file(out, name, ftype, ascii_, exec_, load, data):
    hdr = name.ljust(8).encode() + bytes([ftype, 0xFF if ascii_ else 0, 0]) \
        + exec_.to_bytes(2, 'big') + load.to_bytes(2, 'big')
    dg_block(out, 0, hdr, 128)
    for i in range(0, len(data), 255):
        dg_block(out, 1, data[i:i + 255], 128 if i == 0 else 0)
    dg_block(out, 0xFF, b'', 0)

def make_dragon(path, d):
    out = bytearray()
    basic = bytes([0x1E, 0x10, 0, 10, 0x87, 0x20, 0x22, 0x48, 0x49, 0x22, 0, 0, 0])
    code = os.urandom(3000)
    text = b'SOME DATA\r' * 40
    dg_file(out, 'PROG', 0, False, 0, 0, basic)
    dg_file(out, 'GAME', 2, False, 0x3010, 0x3000, code)
    dg_file(out, 'DATA', 1, True, 0, 0, text)
    open(path, 'wb').write(out)
    hdr = lambda t, load, n, ex: bytes([0x55, t]) + load.to_bytes(2, 'big') + n.to_bytes(2, 'big') + ex.to_bytes(2, 'big') + b'\xaa'
    open(d + '/PROG', 'wb').write(hdr(1, 0x2401, len(basic), 0x8B8D) + basic)
    open(d + '/GAME', 'wb').write(hdr(2, 0x3000, len(code), 0x3010) + code)
    open(d + '/DATA', 'wb').write(text)

def list_tape(path):
    t = open(path, 'rb').read()
    files = []
    if t[:8] == MARK:
        offs = [i for i in range(0, len(t) - 7) if t[i:i + 8] == MARK]
        if any(o % 8 for o in offs): print('ERROR a block not at a multiple of 8')
        blocks = [t[o + 8:(offs[k + 1] if k + 1 < len(offs) else len(t))] for k, o in enumerate(offs)]
        i = 0
        while i < len(blocks):
            b = blocks[i]
            kind = {0xD3: 'BASIC', 0xD0: 'binary', 0xEA: 'ASCII'}.get(b[0]) if len(b) >= 16 and b[:10] == bytes([b[0]]) * 10 else None
            if kind is None:
                files.append(('block', 'data', blocks[i])); i += 1; continue
            name = b[10:16].decode('latin-1').rstrip()
            if kind == 'ASCII':
                data, i = b'', i + 1
                while i < len(blocks):
                    c = blocks[i]; i += 1
                    if 0x1A in c: data += c[:c.index(0x1A)]; break
                    data += c
            elif kind == 'binary':
                c = blocks[i + 1]; s, e = int.from_bytes(c[0:2], 'little'), int.from_bytes(c[2:4], 'little')
                data, i = c[:6 + e - s + 1], i + 2
            else:
                data, i = blocks[i + 1], i + 2
                # to the end of the program
                k = 0
                while k + 1 < len(data):
                    link = data[k] | data[k + 1] << 8
                    if link == 0: data = data[:k + 2]; break
                    k = link - 0x8001
            files.append((name, kind, data))
    else:
        p, blocks, bad = 0, [], 0
        while p < len(t):
            if t[p] == 0x3C and p + 3 <= len(t) and (p == 0 or t[p - 1] == 0x55) and t[p + 1] in (0, 1, 0xFF):
                ty, n = t[p + 1], t[p + 2]
                data = t[p + 3:p + 3 + n]
                if (ty + n + sum(data)) & 0xFF != t[p + 3 + n]: bad += 1
                blocks.append((ty, data)); p += 4 + n
            else: p += 1
        if bad: print('ERROR', bad, 'bad checksums')
        i = 0
        while i < len(blocks):
            ty, data = blocks[i]
            if ty != 0: files.append(('block', 'data', data)); i += 1; continue
            name = data[:8].decode('latin-1').rstrip()
            kind = ['BASIC', 'data', 'machine code'][data[8]] if data[8] < 3 else 'type %d' % data[8]
            body, i = b'', i + 1
            while i < len(blocks) and blocks[i][0] == 1: body += blocks[i][1]; i += 1
            if i < len(blocks) and blocks[i][0] == 0xFF: i += 1
            else: print('ERROR', name, 'has no end block')
            files.append((name, kind, body))
    for name, kind, data in files:
        print(name, kind, len(data), hashlib.md5(data).hexdigest())

if __name__ == '__main__':
    {'make-msx': lambda: make_msx(sys.argv[2], sys.argv[3]),
     'make-dragon': lambda: make_dragon(sys.argv[2], sys.argv[3]),
     'list': lambda: list_tape(sys.argv[2])}[sys.argv[1]]()
