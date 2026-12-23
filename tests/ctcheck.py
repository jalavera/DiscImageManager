"""Checks ImageDisk (.imd), Teledisk (.td0) and FDCOPY (.cfi) support.
Makes the containers from a raw DOS floppy with independent writers (ctref.py),
has DIM (cttest) open them and save them as raw, IMD and CFI, and compares.
Usage: python3 ctcheck.py <cttest program> <raw floppy .img> <work folder>"""
import sys, os, struct, subprocess
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from ctref import *
prog, base, work = sys.argv[1], sys.argv[2], sys.argv[3]
os.makedirs(work, exist_ok=True)
raw = open(base, 'rb').read()
size = struct.unpack('<H', raw[11:13])[0]; spt = struct.unpack('<H', raw[24:26])[0]
heads = struct.unpack('<H', raw[26:28])[0]; cyls = len(raw) // (size * spt * heads)
tracks = []
for c in range(cyls):
    for h in range(heads):
        order = list(range(1, spt + 1))
        if c == 3: order = order[::2] + order[1::2]   # sectors interleaved on one track
        secs = []
        for sid in order:
            o = ((c * heads + h) * spt + sid - 1) * size; d = raw[o:o + size]
            ty = 2 if d == bytes([d[0]]) * size else 1
            if c == 5 and h == 1 and sid == 2: ty += 2  # a deleted data mark
            secs.append(dict(id=sid, cyl=c, head=h, size=size, type=ty, data=d))
        tracks.append(dict(mode=3 if spt >= 15 else 5, cyl=c, head=h, secs=secs))
files = {'ref.imd': imd_write(tracks), 'ref.cfi': cfi_write(raw, spt * size)}
for adv in (False, True):
    tt = []
    for t in tracks:
        secs = []
        for k, s in enumerate(t['secs']):
            d = s['data']; enc = 1 if d == d[0:2] * (size // 2) else (2 if k % 2 else 0)
            secs.append(dict(id=s['id'], cyl=s['cyl'], head=s['head'], size=size, data=d, enc=enc,
                             syn=4 if s['type'] in (3, 4) else 0))
        tt.append(dict(cyl=t['cyl'], head=t['head'], secs=secs))
    files['ref_%s.td0' % ('adv' if adv else 'norm')] = td0_write(tt, rate=2 if spt >= 15 else 0,
                                                                 advanced=adv, comment='Test\r\ndisc')
bad = 0
def check(ok, what):
    global bad
    print(('  ok   ' if ok else '  FAIL ') + what)
    if not ok: bad += 1
for name, data in files.items():
    src = os.path.join(work, name); open(src, 'wb').write(data)
    outs = [os.path.join(work, 'out_' + name + e) for e in ('.img', '.imd', '.cfi')]
    r = subprocess.run([prog, src] + outs, capture_output=True, text=True)
    print(r.stdout.strip())
    check('container=' in r.stdout and 'container=0' not in r.stdout, name + ' opened as a container')
    check(os.path.exists(outs[0]) and open(outs[0], 'rb').read() == raw, name + ' -> raw image the same')
    imd = imd_read(open(outs[1], 'rb').read())
    check(raw_from_tracks(imd, spt, size) == raw, name + ' -> IMD has the same data')
    if name != 'ref.cfi':
        check([s['id'] for s in imd[3 * heads]['secs']] == list(range(1, spt + 1))[::2] + list(range(1, spt + 1))[1::2],
              name + ' -> IMD keeps the sector order')
        check([s['type'] for t in imd if t['cyl'] == 5 and t['head'] == 1 for s in t['secs'] if s['id'] == 2][0] in (3, 4),
              name + ' -> IMD keeps the deleted mark')
    check(cfi_read(open(outs[2], 'rb').read()) == raw, name + ' -> CFI has the same data')
sys.exit(1 if bad else 0)
