#!/bin/bash
# BASIC listings of the file viewer, checked against other programs: petcat
# (VICE) for Commodore, listbasic (Fuse) for the Spectrum, PC-BASIC for
# GW-BASIC. MSX, CPC, Dragon and CoCo: programs tokenised by tokbasic.py must
# list as their source; and numbers and variables made byte by byte.
# Usage: basiccheck.sh <folder for the work files>   (needs build/basictest)
w=$1; mkdir -p "$w"; status=0; D=$(dirname $0); T=$D/../build/basictest; S=$D/basic
fail(){ echo "  FAIL $*"; status=1; }
ok(){ echo "  ok   $*"; }
echo "== Commodore, with petcat"
petcat -w2 -o "$w/c64.prg" -- "$S/c64.txt"; petcat -w3 -l 1001 -o "$w/c16.prg" -- "$S/c16.txt"
petcat -w70 -o "$w/c128.prg" -- "$S/c128.txt"
for x in "c64 cbm2 -2" "c16 cbm35 -3" "c128 cbm7 -70"; do set -- $x
 petcat $3 -- "$w/$1.prg" 2>/dev/null | grep -v "^$\|^;\|^==" | sed 's/^ *//;s/ *$//' | tr 'a-z' 'A-Z' > "$w/$1.ref"
 $T "$w/$1.prg" $2 | sed 's/ *$//' | tr 'a-z' 'A-Z' > "$w/$1.dim"
 cmp -s "$w/$1.ref" "$w/$1.dim" && ok "$2 as petcat lists it" || { diff "$w/$1.ref" "$w/$1.dim" | head; fail "$2"; }
done
echo "== Commodore, saved as petcat's text"
python3 "$D/cbmbytes.py" "$w/bytes.prg"
for x in "c64 cbm2 -2 -w2" "c16 cbm35 -3 -w3" "c128 cbm7 -70 -w70" "bytes cbm2 -2 -w2" "bytes cbm35 -3 -w3" "bytes cbm7 -70 -w70"; do set -- $x
 petcat $3 -o "$w/$1-$2.pref" -- "$w/$1.prg" 2>/dev/null
 $T "$w/$1.prg" $2 petcat > "$w/$1-$2.pdim"
 cmp -s "$w/$1-$2.pref" "$w/$1-$2.pdim" && ok "$1 ($2) exactly as petcat writes it" || { diff "$w/$1-$2.pref" "$w/$1-$2.pdim" | head; fail "$1 $2 petcat text"; }
 # And petcat makes the same program again from it (but for the program of every byte)
 if [ $1 != bytes ]; then
  l=$(od -An -tx1 -N2 "$w/$1.prg" | tr -d ' '); l=${l:2:2}${l:0:2}
  petcat $4 -l $l -o "$w/$1-again.prg" -- "$w/$1-$2.pdim" 2>/dev/null
  cmp -s "$w/$1.prg" "$w/$1-again.prg" && ok "  petcat turns it back into the same program" || fail "$1 back with petcat"
 fi
done
echo "== Commodore, saved as tok64's and BasText's text"
# (cbmtext.prg is cbmtext.txt made by petcat; the expected texts were checked by
# hand against the sources of tok64 and BasText 1.2)
for f in tok64 bastext bastextu; do
 $T "$S/cbmtext.prg" cbm2 $f patos > "$w/cbmtext.$f"
 cmp -s "$S/cbmtext.$f" "$w/cbmtext.$f" && ok "$f as expected" || { diff "$S/cbmtext.$f" "$w/cbmtext.$f"; fail "$f"; }
done
echo "== Spectrum, with listbasic"
python3 "$D/zxbasic.py" "$S/zx.txt" "$w/zx.bin" "$w/zx.tap"
listbasic "$w/zx.tap" | sed 's/^ //' > "$w/zx.ref"
$T "$w/zx.bin" spectrum > "$w/zx.dim"
cmp -s "$w/zx.ref" "$w/zx.dim" && ok "as listbasic lists it, spaces and all" || { diff "$w/zx.ref" "$w/zx.dim"; fail "spectrum"; }
diff -q <(tr -d ' ' < "$S/zx.txt") <(tr -d ' ' < "$w/zx.dim") >/dev/null && ok "and as the source" || fail "spectrum source"
echo "== GW-BASIC, with PC-BASIC"
for f in gw gw2; do
 tr -d '\r' < "$S/$f.txt" | sed 's/$/\r/' > "$w/$f.txt"
 timeout 120 pcbasic --convert=B "$w/$f.txt" "$w/$f.bas" >/dev/null 2>&1
 timeout 120 pcbasic --convert=A "$w/$f.bas" "$w/$f.ref" >/dev/null 2>&1
 $T "$w/$f.bas" gw > "$w/$f.dim"
 cmp -s <(tr -d '\r\032' < "$w/$f.ref" | sed '/^$/d') "$w/$f.dim" && ok "$f as PC-BASIC lists it" \
  || { diff <(tr -d '\r\032' < "$w/$f.ref") "$w/$f.dim"; fail "$f"; }
done
echo "== MSX, CPC, Dragon, CoCo: tokenised, then listed"
for x in "msx msx" "cpc cpc" "dg dragon" "dg coco"; do set -- $x
 python3 "$D/tokbasic.py" $2 "$S/$1.txt" "$w/$1-$2.bin"
 $T "$w/$1-$2.bin" $2 > "$w/$1-$2.dim"
 cmp -s "$S/$1.txt" "$w/$1-$2.dim" && ok "$2" || { diff "$S/$1.txt" "$w/$1-$2.dim"; fail "$2"; }
done
python3 - "$w" <<'PY'
import struct,sys
w=sys.argv[1]
body=bytes([0x0D,0,0,ord('a')|0x80,0xEF,0x1F,0,0,0,0x40,0x81,1,2,0,0,ord('b')|0x80,0xEF,0x19,200,
 1,3,0,0,ord('c')|0x80,0xEF,0x22,ord('x'),0x22,1,0x0D,0,0,ord('d')|0x80,0xEF,0x1C,0xFF,0,
 1,0x0D,0,0,ord('e')|0x80,0xEF,0x1A,0xE8,3,1,0xA0,0x20,0x1E,10,0,1,0x0D,0,0,ord('x')|0x80,0xEF,0x15,0])
open(w+'/cpcnum.bin','wb').write(struct.pack('<HH',len(body)+4,10)+body+b'\0\0')
b=bytes([65,0xEF,0x1D,0x41,0x15,0,0,58,66,0xEF,0x0F,200,58,67,0xEF,0x18,58,68,0xEF,0xF2,0x1C,0xD2,4,
 58,69,0xEF,0x0C,0xFF,0,58,70,0xEF,0x1F,0x41,0x15,0,0,0,0,0,0,58,0x89,0x20,0x0E,10,0])+b'\0'
open(w+'/msxnum.bin','wb').write(b'\xff'+struct.pack('<HH',0x8001+4+len(b),10)+b+b'\0\0')
PY
[ "$($T "$w/cpcnum.bin" cpc)" = '10 a=1.5:b%=200:c$="x":d=&FF:e=1000:GOTO 10:x=7' ] && ok "CPC numbers and variables" || fail "CPC numbers"
[ "$($T "$w/msxnum.bin" msx)" = '10 A=1.5!:B=200:C=7:D=-1234:E=&HFF:F=1.5:GOTO 10' ] && ok "MSX numbers" || fail "MSX numbers"
echo "== not programs"
bad=0
for k in $(seq 1 20); do head -c 3000 /dev/urandom > "$w/rnd.bin"
 for d in cbm2 spectrum cpc msx gw dragon coco; do $T "$w/rnd.bin" $d >/dev/null && bad=1; done; done
[ $bad = 0 ] && ok "random data is never taken for a program" || fail "random data listed"
exit $status
