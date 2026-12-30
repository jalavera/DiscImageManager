#!/bin/bash
# DragonDOS discs (.vdk, .dsk) made and changed by DIM, checked with dgcheck.py.
# Usage: dragoncheck.sh <folder for the work files> [<a disc made by DragonDOS>]
#  The second, if given, is toolshed's "dragondos mame.vdk": five BASIC files
#  saved by DragonDOS 1.0 in MAME; DIM must make the same disc, byte for byte.
w=$1; mkdir -p "$w"; status=0; D=$(dirname $0); T=$D/../build/fstest
fail(){ echo "  FAIL $*"; status=1; }
ok(){ echo "  ok   $*"; }
chk(){ python3 "$D/dgcheck.py" "$1" > "$w/c.txt" || { cat "$w/c.txt"; return 1; }; }
same(){ python3 "$D/dgcheck.py" "$1" get "$2" "$w/r.out" >/dev/null 2>&1; cmp -s "$w/r.out" "$3"; }
python3 -c "
import os
for n,s in [('a',41),('b',256),('c',257),('d',5000),('e',70000),('f',0),('g',2000)]:
    open('$w/'+n,'wb').write(os.urandom(s))
# a BASIC file with its DragonDOS header
open('$w/basic','wb').write(bytes([0x55,1,0x24,0x01,0,4,0x8B,0x8D,0xAA])+b'\x00\x00\x00\x00')"

if [ -f "$2" ]; then
 echo "== the same disc as DragonDOS 1.0 makes"
 $T "open|$2" "get|1:HW1.BAS|$w/hw.bas" >/dev/null
 args=(); for i in 1 2 3 4 5; do args+=("add|$w/hw.bas|1|HW$i.BAS"); done
 $T "new|13|0" "${args[@]}" "save|$w/m.vdk" >/dev/null || fail "DIM"
 cmp -s <(tail -c +13 "$2") <(tail -c +13 "$w/m.vdk") && ok "identical, byte for byte" || fail "not the same disc"
fi

echo "== new discs, files written, deleted, renamed"
for m in 0 1 2 3; do
 rm -f "$w/n.vdk"
 $T "new|13|$m" "add|$w/a|1|SMALL.BAS" "add|$w/b|1|ONE.DAT" "add|$w/c|1|TWO.DAT" "add|$w/d|1|MID.BIN" \
    "add|$w/e|1|BIG.DAT" "add|$w/f|1|EMPTY.DAT" "add|$w/basic|1|PROG.BAS" "del|1:ONE.DAT" "add|$w/g|1|NEW.DAT" \
    "ren|1:TWO.DAT|RENAMED.DAT" "attr|1:MID.BIN|L" "save|$w/n.vdk" info > "$w/l.txt" || { cat "$w/l.txt"; fail "$m: DIM"; continue; }
 chk "$w/n.vdk" || { fail "$m: check"; continue; }
 bad=0
 for f in "SMALL.BAS a" "RENAMED.DAT c" "MID.BIN d" "BIG.DAT e" "EMPTY.DAT f" "NEW.DAT g" "PROG.BAS basic"; do
  set -- $f; same "$w/n.vdk" $1 "$w/$2" || { bad=1; echo "    $1"; }; done
 grep -q "^ONE.DAT" "$w/c.txt" && bad=1
 [ $bad = 0 ] && ok "$(grep format: "$w/l.txt" | cut -c9-)" || fail "$m: files"
done

echo "== fragmented: continuation entries"
rm -f "$w/x.vdk"; args=()
for i in $(seq 1 60); do args+=("add|$w/b|1|F$i.DAT"); done
for i in $(seq 1 2 60); do args+=("del|1:F$i.DAT"); done
$T "new|13|0" "${args[@]}" "add|$w/d|1|SPREAD.DAT" "add|$w/e|1|BIG.DAT" "save|$w/x.vdk" >/dev/null || fail "fragmented: DIM"
chk "$w/x.vdk" && same "$w/x.vdk" SPREAD.DAT "$w/d" && same "$w/x.vdk" BIG.DAT "$w/e" && ok "files in many pieces" || fail "fragmented"
python3 -c "
d=open('$w/x.vdk','rb').read(); b=12+(20*18+2)*256
print(sum(1 for n in range(160) if d[b+(n//10)*256+(n%10)*25]&0xA1==0x01))" | grep -qv "^0$" && ok "continuation entries were needed" || fail "no continuation entries"

echo "== a full directory and a full disc"
rm -f "$w/x.vdk"; args=()
for i in $(seq 1 161); do args+=("add|$w/f|1|E$i.DAT"); done
$T "new|13|0" "${args[@]}" "save|$w/x.vdk" > "$w/o.txt"
grep -q "FAIL add.*E161.DAT (-4)" "$w/o.txt" && [ $(grep -c FAIL "$w/o.txt") = 1 ] && chk "$w/x.vdk" \
 && ok "160 entries, the 161st refused" || { cat "$w/o.txt" | head -3; fail "full directory"; }
python3 -c "import os; open('$w/huge','wb').write(os.urandom(150000))"
$T "new|13|0" "add|$w/huge|1|ONE.DAT" "add|$w/huge|1|TWO.DAT" "save|$w/x.vdk" > "$w/o.txt"
grep -q "FAIL add.*TWO.DAT (-2)" "$w/o.txt" && chk "$w/x.vdk" && same "$w/x.vdk" ONE.DAT "$w/huge" \
 && ok "the second does not fit, and the disc is still correct" || { cat "$w/o.txt"; fail "full disc"; }

echo "== raw .dsk (no header)"
tail -c +13 "$w/n.vdk" > "$w/raw.dsk"
$T "open|$w/raw.dsk" info "add|$w/a|1|MORE.BAS" "save|$w/raw2.dsk" > "$w/l.txt" || fail "raw: DIM"
[ $(stat -c%s "$w/raw2.dsk") = $(stat -c%s "$w/raw.dsk") ] && chk "$w/raw2.dsk" && same "$w/raw2.dsk" MORE.BAS "$w/a" \
 && ok "read and written, still raw" || fail "raw"
exit $status
