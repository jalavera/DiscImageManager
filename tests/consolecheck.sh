#!/bin/bash
# DIMConsole's command line (convert, list), checked with VICE's c1541.
# Usage: consolecheck.sh <DIMConsole> <work folder>
# Needs: c1541 (VICE), and the tapes that taptest makes in build/tap.
C="$1"; W="$2"
mkdir -p "$W"
pass=0; failn=0
ok(){ echo "ok   $1"; pass=$((pass+1)); }
bad(){ echo "FAIL $1"; failn=$((failn+1)); }

# A tape with some programs, made by c1541 from a disc of its own
c1541 -format "test,01" d64 "$W/src.d64" >/dev/null
printf '10 PRINT "HOLA"\n20 GOTO 10\n' > "$W/a.txt"
petcat -w2 -o "$W/a.prg" -- "$W/a.txt"
head -c 3000 /dev/urandom > "$W/b.bin"; { printf '\x00\xc0'; cat "$W/b.bin"; } > "$W/b.prg"
c1541 -attach "$W/src.d64" -write "$W/a.prg" "basic prog" -write "$W/b.prg" "data" >/dev/null

check(){ # image, name in it, file it must hold
 local d="$W/check.d64"
 rm -f "$d"
 c1541 -format "chk,01" d64 "$d" >/dev/null
 case "$1" in
  *.t64) c1541 -attach "$d" -tape "$1" >/dev/null 2>&1 ;;
  *) cp "$1" "$d" ;;
 esac
 rm -f "$W/out.prg"
 c1541 -attach "$d" -read "$2" "$W/out.prg" >/dev/null 2>&1
 cmp -s "$W/out.prg" "$3"
}

# disc -> tape -> T64 -> disc, for each machine
for m in c64 vic20 c16; do
 for v in "" --ntsc; do
  n="$m${v:+-ntsc}"
  "$C" convert "$W/src.d64" "$W/$n.tap" --machine $m $v --force >/dev/null || { bad "d64 -> $n.tap"; continue; }
  "$C" convert "$W/$n.tap" "$W/$n.t64" --force >/dev/null || { bad "$n.tap -> t64"; continue; }
  "$C" convert "$W/$n.tap" "$W/$n.d64" --force >/dev/null || { bad "$n.tap -> d64"; continue; }
  if check "$W/$n.t64" "basic prog" "$W/a.prg" && check "$W/$n.t64" "data" "$W/b.prg"
  then ok "$n: tap -> t64 (read by c1541)"; else bad "$n: tap -> t64"; fi
  if check "$W/$n.d64" "basic prog" "$W/a.prg" && check "$W/$n.d64" "data" "$W/b.prg"
  then ok "$n: tap -> d64 (read by c1541)"; else bad "$n: tap -> d64"; fi
 done
done
# Other Commodore types
for e in d71 d81 t64; do
 "$C" convert "$W/src.d64" "$W/x.$e" --force >/dev/null && "$C" convert "$W/x.$e" "$W/x_$e.d64" --force >/dev/null \
 && check "$W/x_$e.d64" "data" "$W/b.prg" && ok "d64 -> $e -> d64" || bad "d64 -> $e -> d64"
done
"$C" convert "$W/src.d64" "$W/x.g64" --force >/dev/null && [ -s "$W/x.g64" ] && ok "d64 -> g64" || bad "d64 -> g64"
# Through sound
"$C" convert "$W/src.d64" "$W/s.flac.xz" --machine c64 --force >/dev/null \
 && "$C" convert "$W/s.flac.xz" "$W/s.d64" --machine c64 --force >/dev/null \
 && check "$W/s.d64" "data" "$W/b.prg" && ok "d64 -> .flac.xz -> d64" || bad "d64 -> .flac.xz -> d64"
# Refusals (and their exit codes)
"$C" convert "$W/src.d64" "$W/x.zip" --force >/dev/null 2>&1; [ $? -eq 1 ] && ok "refuses .zip" || bad "refuses .zip"
"$C" convert "$W/nothere.tap" "$W/y.d64" >/dev/null 2>&1; [ $? -eq 1 ] && ok "no such file" || bad "no such file"
"$C" convert "$W/src.d64" "$W/c64.tap" >/dev/null 2>&1; [ $? -eq 1 ] && ok "will not overwrite" || bad "will not overwrite"
"$C" convert "$W/src.d64" >/dev/null 2>&1; [ $? -eq 2 ] && ok "bad usage" || bad "bad usage"
"$C" list "$W/c64.t64" | grep -qi "basic prog" && ok "list" || bad "list"
# The console itself, fed from a pipe, ends at the end of its input
echo "help" | timeout 20 "$C" >/dev/null 2>&1; [ $? -ne 124 ] && ok "console ends with its input" || bad "console ends with its input"

echo "consolecheck: $pass ok, $failn failed"
[ $failn -eq 0 ]
