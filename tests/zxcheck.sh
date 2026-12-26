#!/bin/bash
# Checks the Spectrum +3 / Amstrad CPC / PCW discs made by zxtest with cpmtools:
# fsck.cpm finds no errors, cpmls sees the files, and a file written by
# cpmtools is read back, as one written by Disc Image Manager is by cpmtools.
# Usage: zxcheck.sh <folder of zxtest>
dir=$1
fail=0
check() { if [ "$1" = 0 ]; then echo "  ok   $2"; else echo "  FAIL $2"; fail=1; fi; }
for pair in cpcdata:cpcdata cpcsys:cpcsys plus3:pcw pcw720:cf2dd pcw180:pcw; do
  img=${pair%%:*}; fmt=${pair##*:}
  for f in "$img.dsk" "${img}_edited.dsk"; do
    fsck.cpm -f $fmt -T dsk -n "$dir/$f" > "$dir/$f.fsck" 2>&1
    ! grep -qi "error\|bad\|illegal" "$dir/$f.fsck"; check $? "$f: fsck.cpm"
  done
  n=$(cpmls -f $fmt -T dsk "$dir/$img.dsk" 0:* 3:* 2>/dev/null | grep -ci "small.bin\|big.dat\|huge.dat\|user3.txt")
  want=4; [ $img = pcw180 ] && want=3
  [ "$n" = $want ]; check $? "$img.dsk: cpmls sees the $want files"
  rm -f "$dir/out.bin"
  cpmcp -f $fmt -T dsk "$dir/$img.dsk" 3:user3.txt "$dir/out.bin" 2>/dev/null
  [ "$(stat -c %s "$dir/out.bin" 2>/dev/null)" = 384 ]; check $? "$img.dsk: cpmcp copies a file of user 3 out"
  # Written by cpmtools, read by DIM
  cp "$dir/${img}_edited.dsk" "$dir/${img}_cpm.dsk"
  head -c 5000 /dev/urandom > "$dir/rnd.bin"
  cpmcp -f $fmt -T dsk "$dir/${img}_cpm.dsk" "$dir/rnd.bin" 0:rnd.bin
  ./build/zxtest --get "$dir/${img}_cpm.dsk" RND.BIN "$dir/rnd.out" > /dev/null
  cmp -s -n 5000 "$dir/rnd.bin" "$dir/rnd.out"; check $? "$img: a file written by cpmtools is read"
done
exit $fail
