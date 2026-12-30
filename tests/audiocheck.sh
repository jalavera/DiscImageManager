#!/bin/bash
# Tapes as sound: the FLAC reader against the reference decoder, the FLAC writer
# checked with flac -t, round trips of every kind of tape, and recordings
# damaged in several ways (inverted, faster, slower, filtered, quiet, noisy).
# Needs the tapes made by taptest (build/tap) and zxtest (build/zx), flac and sox.
set -u
A=./build/audiotest
W=${1:-build/audio}
mkdir -p "$W"
status=0
ok(){ echo "ok   $*"; }
bad(){ echo "FAIL $*"; status=1; }

# FLAC reading: files from the reference encoder, many settings
sox -n -r 44100 -b 16 -c 1 "$W/m16.wav" synth 5 square 1000 sine 333 vol 0.6
sox -n -r 48000 -b 16 -c 1 "$W/noise.wav" synth 3 whitenoise vol 0.3
sox -n -r 96000 -b 24 -c 2 "$W/s24.wav" synth 2 sine 440 sine 660 vol 0.7
for src in m16 noise s24; do
 for lvl in 0 5 8; do
  flac -s -f -$lvl "$W/$src.wav" -o "$W/${src}_$lvl.flac" 2>/dev/null
 done
done
flac -s -f -8 -b 1152 --lax -l 32 "$W/noise.wav" -o "$W/noise_lpc32.flac" 2>/dev/null
for f in "$W"/*_?.flac "$W"/noise_lpc32.flac; do
 $A copy "$f" "$f.ours.wav" >/dev/null || { bad "read $f"; continue; }
 flac -s -f -d "$f" -o "$f.ref.wav" 2>/dev/null
 # ours is one channel, 16 bit: mix the reference the same way
 sox "$f.ref.wav" -b 16 -c 1 "$f.ref1.wav" remix - 2>/dev/null || cp "$f.ref.wav" "$f.ref1.wav"
 if python3 - "$f.ours.wav" "$f.ref1.wav" <<'PY'
import sys,wave,struct
a=wave.open(sys.argv[1]); b=wave.open(sys.argv[2])
x=struct.unpack('<%dh'%a.getnframes(),a.readframes(a.getnframes()))
y=struct.unpack('<%dh'%b.getnframes(),b.readframes(b.getnframes()))
sys.exit(0 if len(x)==len(y) and max(abs(p-q) for p,q in zip(x,y))<=2 else 1)
PY
 then ok "FLAC read $(basename "$f")"; else bad "FLAC read $(basename "$f")"; fi
done
# FLAC writing
for src in m16 noise; do
 $A copy "$W/$src.wav" "$W/$src.ours.flac" >/dev/null
 if flac -s -t "$W/$src.ours.flac" 2>/dev/null; then
  flac -s -f -d "$W/$src.ours.flac" -o "$W/$src.back.wav" 2>/dev/null
  if cmp -s <(sox "$W/$src.wav" -t raw -) <(sox "$W/$src.back.wav" -t raw -); then ok "FLAC write $src"
  else bad "FLAC write $src (samples differ)"; fi
 else bad "FLAC write $src (flac -t)"; fi
done

# Compressed with xz (.wav.xz, .flac.xz): checked with xz itself, both ways
if command -v xz >/dev/null; then
 for src in m16 noise; do
  $A copy "$W/$src.wav" "$W/$src.plain.wav" >/dev/null
  for e in wav flac; do
   $A copy "$W/$src.wav" "$W/$src.ours.$e.xz" >/dev/null
   $A copy "$W/$src.wav" "$W/$src.plain.$e" >/dev/null
   if xz -t "$W/$src.ours.$e.xz" && xz -dc "$W/$src.ours.$e.xz" | cmp -s - "$W/$src.plain.$e"
   then ok "xz write $src.$e.xz"; else bad "xz write $src.$e.xz"; fi
  done
  for lvl in 0 6 9e; do
   xz -$lvl -c "$W/$src.wav" > "$W/$src.$lvl.wav.xz"
   $A copy "$W/$src.$lvl.wav.xz" "$W/$src.fromxz.wav" >/dev/null
   if cmp -s "$W/$src.fromxz.wav" "$W/$src.plain.wav"; then ok "xz read $src (xz -$lvl)"
   else bad "xz read $src (xz -$lvl)"; fi
  done
 done
 # A whole tape, through a .flac.xz
 $A export build/zx/zx.tzx "$W/xz_tape.flac.xz" 44100 >/dev/null
 if xz -t "$W/xz_tape.flac.xz" && $A compare build/zx/zx.tzx "$W/xz_tape.flac.xz" spectrum >/dev/null
 then ok "tape through .flac.xz"; else bad "tape through .flac.xz"; fi
fi

# Round trips of every kind of tape, through WAV and FLAC
$A mkuef "$W/acorn.uef" >/dev/null || bad "make a UEF"
# MSX and Dragon/CoCo tapes, made by castape.py
mkdir -p "$W/cas"
python3 tests/castape.py make-msx "$W/msx.cas" "$W/cas"
python3 tests/castape.py make-dragon "$W/dragon.cas" "$W/cas"
for x in "build/tap/c64pal.tap c64" "build/tap/c64ntsc.tap c64 ntsc" "build/tap/c64tt.tap c64" \
         "build/tap/vicpal.tap vic20" "build/tap/vicntsc.tap vic20 ntsc" \
         "build/tap/c16pal.tap c16" "build/tap/c16ntsc.tap c16 ntsc" \
         "build/tap/vice_c64pal.tap c64" "build/tap/vice_c16pal.tap c16" \
         "build/zx/zx.tzx spectrum" "build/zx/zx.tap spectrum" "build/zx/fuse.tap spectrum" \
         "build/zx/cpc.cdt cpc" "$W/acorn.uef acorn" "$W/msx.cas msx" "$W/dragon.cas dragon"; do
 set -- $x
 $A roundtrip "$1" "$2" "$W" ${3:-} || status=1
done

# Every TZX block that makes sound (tone, pulses, pure data, direct recording,
# CSW in both packings, generalised data, a loop): 8 standard blocks come back
python3 tests/tzxblocks.py "$W/many.tzx"
$A export "$W/many.tzx" "$W/many.flac" 44100 >/dev/null
if $A import "$W/many.flac" spectrum "$W/many_back.tzx" x noraw | grep -q "^blocks 8 bad 0 "; then ok "TZX sound blocks"
else bad "TZX sound blocks"; fi

# Two recordings of a tape, each with a drop-out in another place: combined,
# every file comes back
for x in "build/zx/zx.tzx spectrum 1.5 60" "build/zx/cpc.cdt cpc 10 50"; do
 set -- $x
 $A export "$1" "$W/m_clean.wav" 44100 >/dev/null
 python3 - "$W/m_clean.wav" "$W/m_a.wav" "$3" "$W/m_b.wav" "$4" <<'PY'
import sys,wave
def drop(src,dst,t):
    w=wave.open(src); n=w.getnframes(); r=w.getframerate(); d=bytearray(w.readframes(n))
    a=int(float(t)*r)*2
    for i in range(a,min(len(d),a+int(0.05*r)*2)): d[i]=0
    o=wave.open(dst,'wb'); o.setnchannels(1); o.setsampwidth(2); o.setframerate(r); o.writeframes(bytes(d)); o.close()
drop(sys.argv[1],sys.argv[2],sys.argv[3]); drop(sys.argv[1],sys.argv[4],sys.argv[5])
PY
 ext=.tzx; [ "$2" = cpc ] && ext=.cdt
 $A merge "$2" "$W/m_out$ext" "$W/m_a.wav" "$W/m_b.wav" >/dev/null
 if $A same "$1" "$W/m_out$ext"; then ok "combined $2"; else bad "combined $2"; fi
done

# Damaged recordings
for x in "build/tap/c64pal.tap c64 c64" "build/zx/zx.tzx spectrum zx" "build/zx/cpc.cdt cpc cpc" "$W/acorn.uef acorn acorn" \
         "$W/msx.cas msx msx" "$W/dragon.cas dragon dragon"; do
 set -- $x
 for fx in "inv:vol -1" "fast:speed 1.04" "slow:speed 0.96" "lowpass:lowpass 3500 lowpass 3500" \
           "quiet:vol 0.05" "band:highpass 400 lowpass 4000 vol 0.7"; do
  n=${fx%%:*}; e=${fx#*:}
  $A export "$1" "$W/d_clean.wav" 44100 >/dev/null
  sox "$W/d_clean.wav" "$W/d_$3_$n.wav" $e 2>/dev/null
  if $A compare "$1" "$W/d_$3_$n.wav" "$2" >/dev/null; then ok "damaged $3 $n"; else bad "damaged $3 $n"; fi
 done
 # Noise on top
 $A export "$1" "$W/d_clean.wav" 44100 >/dev/null
 sox "$W/d_clean.wav" "$W/d_s.wav" vol 0.5 lowpass 6000 2>/dev/null
 sox -n -r 44100 -b 16 -c 1 "$W/d_n.wav" synth "$(soxi -D "$W/d_s.wav")" whitenoise vol 0.08
 sox -m "$W/d_s.wav" "$W/d_n.wav" "$W/d_$3_noise.wav"
 if $A compare "$1" "$W/d_$3_noise.wav" "$2" >/dev/null; then ok "damaged $3 noise"; else bad "damaged $3 noise"; fi
done
exit $status
