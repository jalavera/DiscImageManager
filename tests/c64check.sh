#!/bin/bash
# Checks the images made by c64test with VICE's c1541 and d81check.py.
# Usage: c64check.sh <folder>
d=$1; status=0
fail(){ echo "  FAIL $*"; status=1; }
ok(){ echo "  ok   $*"; }
bam(){ # c1541 -validate rebuilds the BAM from the files: it must not change anything
 cp "$1" /tmp/v.img; c1541 /tmp/v.img -validate >/dev/null 2>&1
 cmp -s "$1" /tmp/v.img && ok "BAM $(basename $1)" || fail "BAM $(basename $1) changed by validate"; }
same(){ # image, name on disc, original data
 rm -f /tmp/r.out; c1541 "$1" -read "$2" /tmp/r.out >/dev/null 2>&1
 cmp -s /tmp/r.out "$3" || fail "$(basename $1): \"$2\" is different"; }
for e in d64 d71 d81; do
 echo "== basic.$e"; c1541 $d/basic.$e -list 2>/dev/null
 bam $d/basic.$e; bam $d/basic_${e}_as.d81
 for s in 1 253 254 255 1000 20000; do
  same $d/basic.$e "file $s" $d/basic_${e}_$s.bin
  same $d/basic_${e}_as.d81 "file $s" $d/basic_${e}_$s.bin
 done
 same $d/basic.$e "renamed 508" $d/basic_${e}_508.bin
 c1541 $d/basic.$e -list 2>/dev/null | grep -q '"file 1" *prg<' && ok "locked" || fail "not locked"
 c1541 $d/basic.$e -list 2>/dev/null | grep -q delme && fail "deleted file still listed"
 python3 - "$d/basic_$e.t64" "$d" "$e" <<'PY' || status=1
import sys,struct
t=open(sys.argv[1],'rb').read(); d,e=sys.argv[2],sys.argv[3]
assert t[:20]==b'C64S tape image file'
n=struct.unpack('<H',t[36:38])[0]; bad=0
for i in range(n):
    x=t[64+i*32:96+i*32]; st,en=struct.unpack('<HH',x[2:6]); off=struct.unpack('<I',x[8:12])[0]
    name=x[16:32].rstrip(b' ').decode('latin1')
    src={'FILE 253':'253','FILE 254':'254','FILE 255':'255','RENAMED 508':'508','FILE 1000':'1000','FILE 20000':'20000'}[name]
    if bytes([st&255,st>>8])+t[off:off+en-st]!=open(f'{d}/basic_{e}_{src}.bin','rb').read(): bad+=1; print('  FAIL t64',name)
print('  ok   t64,',n,'files') if bad==0 and n==6 else sys.exit(1)
PY
done
for e in d64 d71 d81; do
 echo "== stress.$e"; bam $d/stress.$e; n=0
 for f in $(cat $d/stress_$e.lst | tr -d '\r'); do same $d/stress.$e "$(echo $f | tr A-Z a-z)" $d/stress_${e}_$f.bin; n=$((n+1)); done
 ok "$n files compared"
done
echo "== part.d81"; bam $d/part.d81
same $d/part.d81 rootfile $d/part_ROOTFILE.bin
python3 $(dirname $0)/d81check.py $d/part.d81 /ROOTFILE=$d/part_ROOTFILE.bin /GAMES/SMALL=$d/part_GAMES_SMALL.bin \
 /GAMES/BIG=$d/part_GAMES_BIG.bin /GAMES/ARCADE/PACMAN=$d/part_GAMES_ARCADE_PACMAN.bin /UTILS/EDIT=$d/part_UTILS_EDIT.bin > /tmp/p.txt
cat /tmp/p.txt; grep -q "ERRORS: 0" /tmp/p.txt && ! grep -q DIFERENT /tmp/p.txt || status=1
echo "== t64"
python3 - "$d/t64_edited.t64" "$d" <<'PY' || status=1
import sys,struct
t=open(sys.argv[1],'rb').read(); d=sys.argv[2]
assert t[:20]==b'C64S tape image file'
mx,used=struct.unpack('<HH',t[34:38]); assert mx==used==3, (mx,used)
want={'GAME':'t64_GAME.bin','LEVEL2':'t64_LEVEL2.bin','ADDED':'t64_added.bin'}; bad=0
for i in range(used):
    x=t[64+i*32:96+i*32]; st,en=struct.unpack('<HH',x[2:6]); off=struct.unpack('<I',x[8:12])[0]
    name=x[16:32].rstrip(b' ').decode('latin1')
    if bytes([st&255,st>>8])+t[off:off+en-st]!=open(d+'/'+want[name],'rb').read(): bad+=1; print('  FAIL t64',name)
print('  ok   t64 header and data') if bad==0 else sys.exit(1)
PY
bam $d/t64_as.d64; same $d/t64_as.d64 game $d/t64_GAME.bin; same $d/t64_as.d64 level2 $d/t64_LEVEL2.bin
echo "== tap as d64"
bam $d/tap_as.d64; same $d/tap_as.d64 ok $d/tap_OK.bin; same $d/tap_as.d64 bigdata $d/tap_BIGDATA.bin
exit $status
