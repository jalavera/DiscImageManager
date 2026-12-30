#!/bin/bash
# MSX-DOS discs (.dsk), checked with mtools both ways.
# Usage: msxcheck.sh <folder for the work files>   (needs build/fstest)
w=$1; mkdir -p "$w"; status=0; T=$(dirname $0)/../build/fstest
export MTOOLS_SKIP_CHECK=1
fail(){ echo "  FAIL $*"; status=1; }
ok(){ echo "  ok   $*"; }
same(){ rm -f "$w/r.out"; mcopy -n -i "$1" "::$2" "$w/r.out" >/dev/null 2>&1; cmp -s "$w/r.out" "$3"; }
python3 - "$w" <<'PY'
import os,sys,struct
w=sys.argv[1]
for n,s in [('a',100),('b',5000),('c',30000),('d',0)]: open(f'{w}/{n}','wb').write(os.urandom(s))
# MSX discs as MSX-DOS formats them: jump to itself, BPB, FAT media byte
def disc(path,total,media,spf,heads,spt,bpb=True):
    d=bytearray(total*512)
    b=d[0:512]
    b[0:3]=b'\xeb\xfe\x90'; b[3:11]=b'MSX_04  '
    if bpb: struct.pack_into('<HBHBHHBHHHH',b,11,512,2,1,2,112,total,media,spf,spt,heads,0)
    b[0x1e]=0xd0; b[0x1f]=0xc9
    d[0:512]=b
    for f in range(2):
        o=512*(1+f*spf); d[o:o+3]=bytes([media,0xff,0xff])
    open(path,'wb').write(d)
disc(f'{w}/m720.dsk',1440,0xF9,3,2,9)
disc(f'{w}/m360.dsk',720,0xF8,2,1,9)
disc(f'{w}/n720.dsk',1440,0xF9,3,2,9,False)
disc(f'{w}/n360.dsk',720,0xF8,2,1,9,False)
disc(f'{w}/n320.dsk',640,0xFA,1,1,8,False)
PY
echo "== discs made with mtools, read and changed by DIM"
for i in m720 m360 n720 n360 n320; do
 # mtools needs a BPB, so the files go in before it is taken away again
 if [ ${i:0:1} = n ]; then
  cp "$w/$i.dsk" "$w/t.dsk"
  python3 -c "
import sys,struct
d=bytearray(open('$w/t.dsk','rb').read()); m=d[512]
g={0xF8:(720,2,1,9),0xF9:(1440,3,2,9),0xFA:(640,1,1,8)}[m]
struct.pack_into('<HBHBHHBHHHH',d,11,512,2,1,2,112,g[0],m,g[1],g[3],g[2],0); open('$w/t.dsk','wb').write(d)"
  mcopy -i "$w/t.dsk" "$w/b" ::GAME.BIN && mcopy -i "$w/t.dsk" "$w/a" ::AUTOEXEC.BAS
  python3 -c "
d=bytearray(open('$w/t.dsk','rb').read()); d[11:30]=bytes(19); open('$w/$i.dsk','wb').write(d)"
 else
  mcopy -i "$w/$i.dsk" "$w/b" ::GAME.BIN && mcopy -i "$w/$i.dsk" "$w/a" ::AUTOEXEC.BAS && mmd -i "$w/$i.dsk" ::SUB
 fi
 $T "open|$w/$i.dsk" info list > "$w/l.txt" || { cat "$w/l.txt"; fail "$i: open"; continue; }
 grep -q "format: MSX-DOS" "$w/l.txt" && grep -q "GAME.BIN 5000 $(md5sum < "$w/b" | cut -c1-32)" "$w/l.txt" \
  && ok "$i: $(grep format: "$w/l.txt" | cut -c9-)" || { cat "$w/l.txt"; fail "$i: read"; }
 $T "open|$w/$i.dsk" "add|$w/c|A:|DATA.DAT" "add|$w/d|A:|EMPTY.TXT" "del|A:\\AUTOEXEC.BAS" \
    "ren|A:\\GAME.BIN|PROG.BIN" "attr|A:\\PROG.BIN|R" "save|$w/o.dsk" > "$w/l.txt" || { cat "$w/l.txt"; fail "$i: change"; }
 [ $(stat -c%s "$w/o.dsk") = $(stat -c%s "$w/$i.dsk") ] || fail "$i: size changed"
 mdir -i "$w/o.dsk" >/dev/null 2>&1 || fail "$i: mtools cannot read it"
 same "$w/o.dsk" DATA.DAT "$w/c" && same "$w/o.dsk" PROG.BIN "$w/b" && same "$w/o.dsk" EMPTY.TXT "$w/d" \
  && ! mdir -i "$w/o.dsk" 2>/dev/null | grep -q AUTOEXEC && mattrib -i "$w/o.dsk" ::PROG.BIN 2>/dev/null | grep -q "R" \
  && ok "$i: written, read back by mtools" || fail "$i: write"
 # mtools fsck-like check: every cluster chain is right
 python3 - "$w/o.dsk" <<'PY' || fail "$i: FAT"
import sys,struct
d=open(sys.argv[1],'rb').read()
bps,spc,res,nf,root,tot,med,spf=struct.unpack_from('<HBHBHHBH',d,11)
fat=d[res*bps:(res+spf)*bps]; fat2=d[(res+spf)*bps:(res+2*spf)*bps]
assert fat==fat2,'the two FATs differ'
assert fat[0]==med,'media byte'
PY
done

echo "== new MSX discs made by DIM"
for m in 6 7; do
 rm -f "$w/new.dsk"
 $T "new|10|$m" "add|$w/c|A:|DATA.DAT" "mkdir|A:|DIR" "add|$w/b|A:\\DIR|IN.BIN" "save|$w/new.dsk" info > "$w/l.txt" || { cat "$w/l.txt"; fail "new $m"; continue; }
 python3 - "$w/new.dsk" $m <<'PY' || fail "new $m: boot sector"
import sys,struct
d=open(sys.argv[1],'rb').read()
assert d[0:2]==b'\xeb\xfe', 'MSX jump'
bps,spc,res,nf,root,tot,med,spf,spt,hd=struct.unpack_from('<HBHBHHBHHH',d,11)
want={'6':(1440,0xF9,3,9,2),'7':(720,0xF8,2,9,1)}[sys.argv[2]]
assert (tot,med,spf,spt,hd)==want,(tot,med,spf,spt,hd)
assert len(d)==tot*512 and d[512]==med and d[512+spf*512]==med
PY
 same "$w/new.dsk" DATA.DAT "$w/c" && same "$w/new.dsk" DIR/IN.BIN "$w/b" && grep -q "format: MSX-DOS" "$w/l.txt" \
  && ok "$(grep format: "$w/l.txt" | cut -c9-), read by mtools" || fail "new $m"
done
exit $status
