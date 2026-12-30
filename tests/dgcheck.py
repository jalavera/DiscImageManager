#!/usr/bin/env python3
"""Checks a DragonDOS disc image (VDK or raw) on its own, from the documented
format: geometry, the bitmap against the sectors the files use, the copy of the
directory track on track 16, and the chains of entries. Can also extract files.

  dgcheck.py <image>                  check, list the files (name size md5)
  dgcheck.py <image> get <NAME> <out> extract a file
Exit code 1 if anything is wrong."""
import sys, hashlib

def load(path):
    d = open(path, 'rb').read()
    base = 0
    if d[:2] == b'dk':
        base = d[2] | d[3] << 8
    else:
        base = len(d) % 256
    for spt in (18, 36):
        a = base + 20 * spt * 256
        if a + 256 <= len(d):
            t, s = d[a + 0xFC], d[a + 0xFD]
            if s == spt and d[a + 0xFE] == t ^ 0xFF and d[a + 0xFF] == s ^ 0xFF:
                return d, base, t, s
    raise SystemExit('not a DragonDOS disc')

def main():
    d, base, tracks, spt = load(sys.argv[1])
    sec = lambda lsn: d[base + lsn * 256: base + lsn * 256 + 256]
    total = tracks * spt
    dirl, bak = 20 * spt, 16 * spt
    errors = []
    if any(sec(dirl + i) != sec(bak + i) for i in range(18)):
        errors.append('track 16 is not a copy of track 20')
    bitmap = sec(dirl) + sec(dirl + 1)
    free = lambda l: (bitmap[(l // 1440) * 256 + (l % 1440) // 8] >> (l % 8)) & 1
    ent = lambda n: sec(dirl + 2 + n // 10)[(n % 10) * 25:(n % 10) * 25 + 25]
    used = {}
    for l in range(dirl, dirl + 18): used[l] = 'directory'
    for l in range(bak, bak + 18): used[l] = 'directory copy'
    files = {}
    seen_entries = set()
    for n in range(160):
        e = ent(n)
        if e[0] & 0x08: break
        if e[0] & 0x81: continue
        name = bytes(c for c in e[1:9] if c > 32).decode('latin-1')
        ext = bytes(c for c in e[9:12] if c > 32).decode('latin-1')
        if ext: name += '.' + ext
        chain, k, extents = [], n, []
        while True:
            if k in seen_entries: errors.append(f'{name}: entry {k} used twice'); break
            seen_entries.add(k); chain.append(k)
            x = ent(k)
            if k != n and not (x[0] & 0x01): errors.append(f'{name}: entry {k} is not a continuation')
            blocks = x[12:24] if k == n else x[1:22]
            for i in range(0, len(blocks), 3):
                if blocks[i + 2]: extents.append((blocks[i] << 8 | blocks[i + 1], blocks[i + 2]))
            if x[0] & 0x20: k = x[24]
            else: last = x[24]; break
        data = b''
        for lsn, cnt in extents:
            for l in range(lsn, lsn + cnt):
                if l >= total: errors.append(f'{name}: sector {l} past the end'); continue
                if l in used: errors.append(f'{name}: sector {l} also used by {used[l]}')
                used[l] = name
                data += sec(l)
        size = len(data) - (256 - last if last and data else 0)
        files[name] = data[:size]
    for l in range(total):
        if free(l) and l in used: errors.append(f'sector {l} is free in the bitmap but used by {used[l]}')
        if not free(l) and l not in used: errors.append(f'sector {l} is used in the bitmap but by nothing')
    if len(sys.argv) > 3 and sys.argv[2] == 'get':
        open(sys.argv[4], 'wb').write(files[sys.argv[3]])
    else:
        for n, f in files.items(): print(n, len(f), hashlib.md5(f).hexdigest())
        print(f'free {sum(free(l) for l in range(total))} sectors')
    for e in errors: print('ERROR', e)
    sys.exit(1 if errors else 0)

main()
