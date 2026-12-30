#!/bin/bash
# MSX and Dragon/CoCo tapes (.cas): read, changed and made by DIM, checked with
# castape.py; files copied from a tape to a disc (mtools for MSX, dgcheck.py
# for Dragon). Usage: cascheck.sh <folder for the work files>
w=$1; mkdir -p "$w"; status=0; D=$(dirname $0); T=$D/../build/fstest; P="python3 $D/castape.py"
export MTOOLS_SKIP_CHECK=1
fail(){ echo "  FAIL $*"; status=1; }
ok(){ echo "  ok   $*"; }
md(){ md5sum < "$1" | cut -c1-32; }
get(){ rm -f "$w/r.out"; $T "open|$1" "get|$2|$w/r.out" >/dev/null 2>&1; cmp -s "$w/r.out" "$3"; }

echo "== MSX tape"
$P make-msx "$w/m.cas" "$w"
$T "open|$w/m.cas" info list > "$w/l.txt" || { cat "$w/l.txt"; fail "open"; }
grep -q "format: MSX Tape (CAS)" "$w/l.txt" && grep -c "^CAS:" "$w/l.txt" | grep -q 4 && ok "four files" || { cat "$w/l.txt"; fail "list"; }
get "$w/m.cas" CAS:HELLO "$w/HELLO" && ok "BASIC comes out as on a disc (FF and the program)" || fail "BASIC"
get "$w/m.cas" CAS:GAME "$w/GAME" && ok "binary comes out as on a disc (FE and the addresses)" || fail "binary"
get "$w/m.cas" CAS:LIST "$w/LIST" && ok "ASCII: the text" || fail "ASCII"
get "$w/m.cas" "CAS:Block 9" "$w/custom" && ok "a custom block as it is" || fail "custom block"
# Unchanged files keep their blocks; changes give a tape castape.py reads
$P list "$w/m.cas" > "$w/before.txt"
$T "open|$w/m.cas" "add|$w/HELLO|CAS|AGAIN" "add|$w/GAME|CAS|CODE" "add|$w/LIST|CAS|TEXT" \
   "del|CAS:LIST" "ren|CAS:GAME|GAME2" "save|$w/m2.cas" >/dev/null || fail "change"
$P list "$w/m2.cas" > "$w/after.txt"
grep -q ERROR "$w/after.txt" && { cat "$w/after.txt"; fail "castape.py"; }
grep -q "^AGAIN BASIC .* $(md5sum < <(tail -c +2 "$w/HELLO") | cut -c1-32)" "$w/after.txt" \
 && grep -q "^CODE binary 1006 $(md5sum < <(tail -c +2 "$w/GAME") | cut -c1-32)" "$w/after.txt" \
 && grep -q "^TEXT ASCII 700 $(md "$w/LIST")" "$w/after.txt" \
 && grep -q "^GAME2 binary" "$w/after.txt" && ! grep -q "^LIST " "$w/after.txt" \
 && grep -q "^block data 30[0-7] " "$w/after.txt" && ok "files added, deleted, renamed" || { cat "$w/after.txt"; fail "after"; }
[ "$(head -1 "$w/before.txt")" = "$(head -1 "$w/after.txt")" ] && ok "the first file is as it was" || fail "first file changed"
# From the tape to an MSX disc: a binary that BLOAD reads
$T "new|10|6" "add|$w/GAME|A:|GAME.BIN" "save|$w/d.dsk" >/dev/null
rm -f "$w/r.out"; mcopy -n -i "$w/d.dsk" ::GAME.BIN "$w/r.out" 2>/dev/null; cmp -s "$w/r.out" "$w/GAME" && ok "copied onto an MSX disc" || fail "to disc"
# A new tape
rm -f "$w/n.cas"
$T "new|14|0" "add|$w/GAME|CAS|NEWBIN" "add|$w/LIST|CAS|NEWTXT" "save|$w/n.cas" >/dev/null || fail "new tape"
$P list "$w/n.cas" | grep -q "^NEWTXT ASCII 700" && get "$w/n.cas" CAS:NEWBIN "$w/GAME" && ok "new tape" || fail "new tape"

echo "== Dragon/CoCo tape"
$P make-dragon "$w/g.cas" "$w"
$T "open|$w/g.cas" info list > "$w/l.txt" || { cat "$w/l.txt"; fail "open"; }
grep -q "format: Dragon Tape (CAS)" "$w/l.txt" && grep -c "^CAS:" "$w/l.txt" | grep -q 3 && ok "three files" || { cat "$w/l.txt"; fail "list"; }
get "$w/g.cas" CAS:PROG "$w/PROG" && ok "BASIC with a DragonDOS header" || fail "BASIC"
get "$w/g.cas" CAS:GAME "$w/GAME" && ok "machine code with a DragonDOS header" || fail "machine code"
get "$w/g.cas" CAS:DATA "$w/DATA" && ok "data as it is" || fail "data"
$T "open|$w/g.cas" "add|$w/GAME|CAS|COPY" "del|CAS:PROG" "ren|CAS:DATA|TEXT" "save|$w/g2.cas" >/dev/null || fail "change"
$P list "$w/g2.cas" > "$w/after.txt"
grep -q ERROR "$w/after.txt" && { cat "$w/after.txt"; fail "castape.py"; }
grep -q "^COPY machine code 3000 $(md5sum < <(tail -c +10 "$w/GAME") | cut -c1-32)" "$w/after.txt" \
 && grep -q "^TEXT data 400" "$w/after.txt" && ! grep -q "^PROG " "$w/after.txt" && ok "files added, deleted, renamed" \
 || { cat "$w/after.txt"; fail "after"; }
# From the tape to a DragonDOS disc
$T "new|13|0" "add|$w/GAME|1|GAME.BIN" "add|$w/PROG|1|PROG.BAS" "save|$w/d.vdk" >/dev/null
python3 "$D/dgcheck.py" "$w/d.vdk" get GAME.BIN "$w/r.out" >/dev/null && cmp -s "$w/r.out" "$w/GAME" \
 && ok "copied onto a DragonDOS disc" || fail "to disc"
exit $status
