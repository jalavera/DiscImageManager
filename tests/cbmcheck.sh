#!/bin/bash
# G64 and the Commodore disc tools (move, separators, validation), checked with
# VICE's c1541. Usage: cbmcheck.sh <folder for the work files> (needs build/cbmtest)
w=$1; mkdir -p "$w"; status=0; T=$(dirname $0)/../build/cbmtest
fail(){ echo "  FAIL $*"; status=1; }
ok(){ echo "  ok   $*"; }
read1(){ rm -f "$w/r.out"; c1541 "$1" -read "$2" "$w/r.out" >/dev/null 2>&1; cmp -s "$w/r.out" "$3"; }
python3 -c "
import os; o='$w'
open(o+'/f1','wb').write(os.urandom(3000)); open(o+'/f2','wb').write(os.urandom(20000))
open(o+'/f3','wb').write(b'hello')
open(o+'/nf','wb').write(bytes((i*31)&255 for i in range(4000)))"
rm -f "$w"/*.g64 "$w"/*.d64
echo "== G64 made by c1541"
c1541 -format "g64 test,ab" g64 "$w/a.g64" -write "$w/f1" first -write "$w/f2" second -write "$w/f3" third >/dev/null 2>&1
$T open "$w/a.g64" "$w/a.d64" >/dev/null || fail "open"
for f in "first f1" "second f2" "third f3"; do set -- $f
 read1 "$w/a.d64" $1 "$w/$2" && ok "read $1" || fail "read $1"; done
echo "== G64 changed by DIM, read by c1541"
$T edit "$w/a.g64" "$w/b.g64" >/dev/null || fail "edit"
cmp -s <(head -c 700 "$w/a.g64") <(head -c 700 "$w/b.g64") && ok "track table kept" || fail "track table changed"
c1541 -attach "$w/b.g64" -list 2>/dev/null | grep -q first && fail "deleted file still there"
read1 "$w/b.g64" newfile "$w/nf" && ok "new file" || fail "new file"
read1 "$w/b.g64" second "$w/f2" && ok "old file" || fail "old file"
echo "== D64 saved as a new G64"
c1541 -format "new,cd" d64 "$w/c.d64" -write "$w/f2" big -write "$w/f1" small >/dev/null 2>&1
$T open "$w/c.d64" "$w/c.g64" >/dev/null || fail "save g64"
head -c 8 "$w/c.g64" | grep -q "GCR-1541" && ok "G64 header" || fail "G64 header"
read1 "$w/c.g64" big "$w/f2" && read1 "$w/c.g64" small "$w/f1" && ok "c1541 reads it" || fail "c1541 reads it"
echo "== G64 with a damaged sector"
python3 - "$w/a.g64" "$w/bad.g64" <<'PY'
import sys
d=bytearray(open(sys.argv[1],'rb').read()); off=int.from_bytes(d[12+8*4:12+8*4+4],'little')
for i in range(off+2+600,off+2+620): d[i]^=0x5A
open(sys.argv[2],'wb').write(d)
PY
$T open "$w/bad.g64" "$w/bad.d64" >/dev/null
[ $(stat -c%s "$w/bad.d64") = 175531 ] && ok "D64 with error bytes" || fail "no error bytes"
echo "== move and separator"
$T move "$w/c.d64" "$w/m.d64" >/dev/null || fail "move"
c1541 -attach "$w/m.d64" -list 2>/dev/null | sed -n 2,4p > "$w/l.txt"
grep -q small "$w/l.txt" && sed -n 1p "$w/l.txt" | grep -q small && sed -n 2p "$w/l.txt" | grep -q "del" \
 && ok "order: small, separator, big" || { cat "$w/l.txt"; fail "order"; }
read1 "$w/m.d64" big "$w/f2" && ok "files unchanged" || fail "files changed"
echo "== validation"
$T valid "$w/c.d64" >/dev/null && ok "clean disc: no problems" || fail "clean disc"
python3 - "$w/c.d64" "$w/v.d64" <<'PY'
import sys
d=bytearray(open(sys.argv[1],'rb').read()); b=0x16500
for t in (1,2,20,30): d[b+4*t]^=3; d[b+4*t+1]^=0x5A
open(sys.argv[2],'wb').write(d)
PY
$T valid "$w/v.d64" >/dev/null; [ $? -gt 0 ] && ok "damaged BAM found" || fail "damaged BAM not found"
$T valid "$w/v.d64" fix "$w/vf.d64" >/dev/null
cmp -s "$w/c.d64" "$w/vf.d64" && ok "BAM repaired as it was" || fail "BAM not repaired"
exit $status
