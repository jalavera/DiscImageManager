#!/bin/bash
# AmigaDOS images made and changed by DIM, checked with amitools (xdftool fsck,
# which also checks the bitmap and the directory caches) and the other way round.
# Usage: amigacheck.sh <folder for the work files>   (needs build/fstest)
w=$1; mkdir -p "$w"; status=0; T=$(dirname $0)/../build/fstest
fail(){ echo "  FAIL $*"; status=1; }
ok(){ echo "  ok   $*"; }
fsck(){ # image [partition]
 local out; out=$(xdftool "$@" fsck 2>&1)
 echo "$out" | grep -q "Filesystem is clean" && return 0
 echo "$out" | tail -5; return 1; }
same(){ # image, path on the Amiga, original
 rm -f "$w/r.out"; xdftool "$1" read "$2" "$w/r.out" >/dev/null 2>&1; cmp -s "$w/r.out" "$3"; }
python3 -c "
import os
for n,s in [('a',100),('b',488),('c',489),('d',5000),('e',100000),('f',0),('g',36864),('h',37000)]:
    open('$w/'+n,'wb').write(os.urandom(s))"
types="ofs ffs ofs+intl ffs+intl ofs+dc ffs+dc"

echo "== images made by xdftool, changed by DIM"
for t in $types; do
 rm -f "$w/x.adf" "$w/y.adf"
 xdftool "$w/x.adf" create + format "Test" $t + makedir dir1 + write "$w/a" dir1/small \
  + write "$w/d" big + write "$w/e" dir1/huge + makedir dir1/sub + write "$w/b" dir1/sub/b >/dev/null 2>&1
 $T "open|$w/x.adf" "add|$w/c|DF0:|added489" "add|$w/e|DF0:/dir1|huge2" "add|$w/f|DF0:|empty" \
  "add|$w/g|DF0:|exact72" "add|$w/h|DF0:|over72" "mkdir|DF0:|newdir" "add|$w/a|DF0:/newdir|inside" \
  "del|DF0:/big" "ren|DF0:/dir1/small|renamed" "move|DF0:/dir1/renamed|DF0:/newdir" \
  "move|DF0:/dir1/sub|DF0:/newdir" "attr|DF0:/added489|R" "date|DF0:/over72|1999-12-31 23:59:58" \
  "title|NewTitle" "save|$w/y.adf" >/dev/null || fail "$t: a DIM command failed"
 fsck "$w/y.adf" || fail "$t: fsck"
 bad=0
 for f in "added489 c" "dir1/huge e" "dir1/huge2 e" "newdir/inside a" "newdir/renamed a" "empty f" \
          "exact72 g" "over72 h" "newdir/sub/b b"; do
  set -- $f; same "$w/y.adf" $1 "$w/$2" || { bad=1; echo "    $1 is different"; }; done
 xdftool "$w/y.adf" list 2>/dev/null | grep -qw big && bad=1
 xdftool "$w/y.adf" info 2>/dev/null | grep -q NewTitle || xdftool "$w/y.adf" list 2>/dev/null | head -1 | grep -q NewTitle || bad=1
 xdftool "$w/y.adf" list over72 2>/dev/null | grep -q "31.12.1999 23:59:58" || { bad=1; echo "    date"; }
 [ $bad = 0 ] && ok "$t: files, names, title and date" || fail "$t"
done

echo "== DIM reads what xdftool writes"
for t in $types ofs+ln ffs+ln; do
 rm -f "$w/x.adf"
 xdftool "$w/x.adf" create + format "Read $t" $t + makedir d + write "$w/e" d/huge + write "$w/f" empty \
  + write "$w/h" over72 >/dev/null 2>&1
 $T "open|$w/x.adf" list > "$w/l.txt" || fail "$t: open"
 m=$(md5sum < "$w/e" | cut -c1-32); n=$(md5sum < "$w/h" | cut -c1-32)
 grep -q "DF0:/d/huge 100000 $m" "$w/l.txt" && grep -q "DF0:/over72 37000 $n" "$w/l.txt" \
  && grep -q "DF0:/empty 0 -" "$w/l.txt" && ok "$t" || { cat "$w/l.txt"; fail "$t"; }
done

echo "== long names (DOS\\6, DOS\\7)"
for t in ofs+ln ffs+ln; do
 rm -f "$w/x.adf"
 xdftool "$w/x.adf" create + format "Long" $t + write "$w/a" "a name that is a good deal longer than thirty characters" >/dev/null 2>&1
 $T "open|$w/x.adf" "add|$w/e|DF0:|another name much longer than the thirty characters of old" \
  "mkdir|DF0:|a directory with a very long name indeed, really" \
  "add|$w/h|DF0:/a directory with a very long name indeed, really|inside" \
  "ren|DF0:/a name that is a good deal longer than thirty characters|renamed with a name long enough to need it" \
  "date|DF0:/a directory with a very long name indeed, really/inside|2001-02-03 04:05:06" "save|$w/y.adf" list > "$w/l.txt" || { cat "$w/l.txt"; fail "$t: DIM"; }
 fsck "$w/y.adf" && same "$w/y.adf" "another name much longer than the thirty characters of old" "$w/e" \
  && same "$w/y.adf" "a directory with a very long name indeed, really/inside" "$w/h" \
  && same "$w/y.adf" "renamed with a name long enough to need it" "$w/a" && ok "$t" || fail "$t"
done

echo "== international names"
for t in ofs ffs+intl ffs+dc; do
 rm -f "$w/x.adf"
 xdftool "$w/x.adf" create + format "Names" $t >/dev/null 2>&1
 $T "open|$w/x.adf" "add|$w/a|DF0:|Cafè Ñoño" "add|$w/b|DF0:|àbçdé" "mkdir|DF0:|Música" \
  "add|$w/c|DF0:/Música|Lletra·geminada" "save|$w/y.adf" list > "$w/l.txt" || fail "$t: add"
 fsck "$w/y.adf" || fail "$t: fsck"
 xdftool "$w/y.adf" list 2>/dev/null > "$w/xl.txt"
 grep -q "Cafè Ñoño" "$w/xl.txt" && grep -q "Lletra·geminada" "$w/xl.txt" && grep -q "Cafè Ñoño" "$w/l.txt" \
  && ok "$t: names in Latin-1" || { cat "$w/xl.txt"; fail "$t: names"; }
done

echo "== long hash chains, many files"
rm -f "$w/x.adf"
xdftool "$w/x.adf" create + format "Many" ffs+dc >/dev/null 2>&1
args=(); for i in $(seq 1 200); do args+=("add|$w/a|DF0:|file$i"); done
for i in $(seq 1 3 200); do args+=("del|DF0:/file$i"); done
for i in $(seq 3 6 200); do args+=("ren|DF0:/file$i|renamed$i"); done
$T "open|$w/x.adf" "${args[@]}" "save|$w/y.adf" >/dev/null || fail "many: a DIM command failed"
fsck "$w/y.adf" && ok "200 files, some deleted and renamed" || fail "many: fsck"
[ $(xdftool "$w/y.adf" list 2>/dev/null | grep -c "file\|renamed") = 133 ] && ok "133 left" || fail "many: count"

echo "== a full disc"
rm -f "$w/x.adf"; python3 -c "import os; open('$w/big','wb').write(os.urandom(300000))"
xdftool "$w/x.adf" create + format "Full" ofs >/dev/null 2>&1
$T "open|$w/x.adf" "add|$w/big|DF0:|one" "add|$w/big|DF0:|two" "add|$w/big|DF0:|three" "save|$w/y.adf" > "$w/o.txt"
grep -q "FAIL add.*three (-2)" "$w/o.txt" && ok "the third does not fit (disc full)" || { cat "$w/o.txt"; fail "full"; }
fsck "$w/y.adf" && same "$w/y.adf" two "$w/big" && ok "the disc is still correct" || fail "full: fsck"

echo "== new images made by DIM"
for t in 0 1 2 3 4 5 6 7; do for m in 0 1; do
 rm -f "$w/n.adf"
 $T "amtype|$t" "new|4|$m" "mkdir|DF0:|dir" "add|$w/e|DF0:/dir|huge" "add|$w/h|DF0:|over72" "save|$w/n.adf" >/dev/null || fail "new DOS$t ($m)"
 fsck "$w/n.adf" && same "$w/n.adf" dir/huge "$w/e" && same "$w/n.adf" over72 "$w/h" \
  && xdftool "$w/n.adf" list 2>/dev/null | head -1 | grep -q "DOS$t" \
  && ok "DOS\\$t, $([ $m = 0 ] && echo DD || echo HD)" || fail "new DOS$t ($m)"
done; done
rm -f "$w/n.hdf"
$T "amtype|1" "newhdd|4|10485760" "add|$w/e|DH0:|huge" "save|$w/n.hdf" >/dev/null || \
 $T "amtype|1" "newhdd|4|10485760" "add|$w/e|DF0:|huge" "save|$w/n.hdf" >/dev/null || fail "new hard disc"
fsck "$w/n.hdf" && same "$w/n.hdf" huge "$w/e" && ok "hard disc partition, 10 MB" || fail "new hard disc"

echo "== hard disc with a Rigid Disk Block, two partitions"
rm -f "$w/r.hdf"
rdbtool "$w/r.hdf" create size=20Mi + init + add size=40% name=DH0 + add size=40% name=WORK dostype=ffs+dc >/dev/null 2>&1
xdftool "$w/r.hdf" open part=DH0 + format "System" ffs + write "$w/a" small >/dev/null 2>&1
xdftool "$w/r.hdf" open part=WORK + format "Work" ffs+dc + makedir d + write "$w/d" d/big >/dev/null 2>&1
$T "open|$w/r.hdf" list "add|$w/e|DH0:|huge" "part|1" list "add|$w/h|WORK:/d|over72" "save|$w/r2.hdf" > "$w/l.txt" \
 || { cat "$w/l.txt"; fail "rdb: DIM"; }
grep -q "DH0:/small 100" "$w/l.txt" && grep -q "WORK:/d/big 5000" "$w/l.txt" && ok "both partitions read" || { cat "$w/l.txt"; fail "rdb read"; }
xdftool "$w/r2.hdf" open part=DH0 + fsck 2>&1 | grep -q clean && xdftool "$w/r2.hdf" open part=WORK + fsck 2>&1 | grep -q clean \
 && ok "both partitions clean after writing" || fail "rdb fsck"
rm -f "$w/r.out"; xdftool "$w/r2.hdf" open part=DH0 + read huge "$w/r.out" >/dev/null 2>&1; cmp -s "$w/r.out" "$w/e" || fail "rdb DH0 file"
rm -f "$w/r.out"; xdftool "$w/r2.hdf" open part=WORK + read d/over72 "$w/r.out" >/dev/null 2>&1; cmp -s "$w/r.out" "$w/h" || fail "rdb WORK file"
exit $status
