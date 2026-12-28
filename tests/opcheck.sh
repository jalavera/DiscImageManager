#!/bin/bash
# Checks the CD/DVD/Blu-ray images that Disc Image Manager makes, with other
# programs: xorriso, isoinfo (genisoimage), udfinfo (udftools), 7-Zip, bchunk.
# Usage: opcheck.sh <folder>   (build/optest must be there)
T=$PWD/build/optest
dir=$1
[ -d "$dir" ] && chmod -R u+w "$dir"; rm -rf "$dir"; mkdir -p "$dir"; cd "$dir" || exit 1
# xorriso and 7-Zip keep read-only folders from Rock Ridge: make them writable before removing
fresh(){ [ -d x ] && chmod -R u+w x; rm -rf x; mkdir x; }
fail=0
check() { if [ "$1" = 0 ]; then echo "  ok   $2"; else echo "  FAIL $2"; fail=1; fi; }
same() { # same files (not the links)
 (cd "$1" && find . -type f -exec md5sum {} \; | sort -k2) > a.md5
 (cd "$2" && find . -type f -exec md5sum {} \; | sort -k2) > b.md5
 cmp -s a.md5 b.md5
}
# What goes on the discs
mkdir -p src/sub/deep src/boot
echo "hello world" > src/hello.txt
head -c 300000 /dev/urandom > src/sub/random.bin
echo "a long name, with accents" > "src/sub/Fitxer amb nom llarg i accents àèíòú.txt"
head -c 5000 /dev/urandom > src/sub/deep/x.dat
head -c 2048 /dev/urandom > src/boot/boot.img
ln -s hello.txt src/link.txt
cp -r src srcnl; rm srcnl/link.txt
python3 - <<'EOF'
import struct,math
for name,freq,secs in [('a.wav',440,1.5),('b.wav',880,0.7)]:
    n=int(44100*secs)
    data=b''.join(struct.pack('<hh',int(10000*math.sin(2*math.pi*freq*i/44100)),int(8000*math.sin(2*math.pi*freq*1.5*i/44100))) for i in range(n))
    open(name,'wb').write(b'RIFF'+struct.pack('<I',36+len(data))+b'WAVEfmt '+struct.pack('<IHHIIHH',16,1,2,44100,176400,4,16)+b'data'+struct.pack('<I',len(data))+data)
EOF
cat > edc.py <<'EOF'
import sys
tab=[]
for i in range(256):
    e=i
    for _ in range(8): e=(e>>1)^0xD8018001 if e&1 else e>>1
    tab.append(e)
def edc(b):
    c=0
    for x in b: c=(c>>8)^tab[(c^x)&0xFF]
    return c
d=open(sys.argv[1],'rb').read()
bad=0
for s in range(len(d)//2352):
    sec=d[s*2352:(s+1)*2352]
    if not(sec[0]==0 and sec[1:11]==b'\xff'*10 and sec[11]==0): continue
    if sec[15]==1 and edc(sec[0:2064])!=int.from_bytes(sec[2064:2068],'little'): bad+=1
    if sec[15]==2 and edc(sec[16:2072])!=int.from_bytes(sec[2072:2076],'little'): bad+=1
sys.exit(1 if bad else 0)
EOF

echo "== ISO 9660, Joliet, Rock Ridge"
$T new rr.iso iso,joliet,rr src >/dev/null
isoinfo -d -i rr.iso | grep -q "Volume id: DIMTEST"; check $? "isoinfo reads the volume"
isoinfo -l -J -i rr.iso | grep -q "Fitxer amb nom llarg"; check $? "isoinfo: Joliet names"
fresh; xorriso -osirrox on -indev rr.iso -extract / x >/dev/null 2>&1
diff -r src x >/dev/null; check $? "xorriso extracts the same files, with the link (Rock Ridge)"

echo "== UDF"
for r in 0102 0201 0250 0260; do
 $T new u$r.iso iso,joliet,rr,udf=0x$r src >/dev/null
 udfinfo u$r.iso 2>/dev/null | grep -q "udfrev=${r:1:1}.${r:2:2}"; check $? "udfinfo: UDF $r"
 fresh; 7z x -tUDF -ox u$r.iso >/dev/null 2>&1
 same srcnl x; check $? "7-Zip extracts the same files from UDF $r"
done
$T new udfonly.iso udf=0x0250,noiso src >/dev/null
fresh; 7z x -tUDF -ox udfonly.iso >/dev/null 2>&1
same srcnl x; check $? "UDF 2.50 alone (as on Blu-ray)"
genisoimage -quiet -udf -J -R -V GEN -o gen.iso src 2>/dev/null
$T ls gen.iso | grep -q "random.bin 300000"; check $? "reads a UDF image of genisoimage"

echo "== Files over 4 GB"
mkdir -p big; truncate -s 4700000000 big/huge.bin; printf 'END!!' | dd of=big/huge.bin bs=1 seek=4699999995 conv=notrunc 2>/dev/null
$T new big.iso iso,joliet,rr,udf=0x0102 big >/dev/null
xorriso -indev big.iso -find / -exec lsdl 2>/dev/null | grep -q "4700000000"; check $? "xorriso: multi-extent ISO 9660 file"
7z l -tUDF big.iso 2>/dev/null | grep -q "4700000000"; check $? "7-Zip: the UDF file"
$T get big.iso huge.bin huge.out; [ "$(tail -c 5 huge.out)" = "END!!" ]; check $? "DIM reads it back to the end"
rm -f big.iso huge.out big/huge.bin

echo "== BIN/CUE"
$T new raw.cue iso,joliet,rr,raw src >/dev/null
python3 edc.py raw.bin; check $? "every sector has a right EDC"
rm -f bc*; bchunk raw.bin raw.cue bc >/dev/null 2>&1
fresh; xorriso -osirrox on -indev bc01.iso -extract / x >/dev/null 2>&1
diff -r src x >/dev/null; check $? "bchunk: the data track has the files"
$T new mixed.cue iso,joliet,rr,raw src a.wav b.wav >/dev/null
rm -f mx*; bchunk -w mixed.bin mixed.cue mx >/dev/null 2>&1
python3 -c "
import sys
a=open('a.wav','rb').read()[44:]; t=open('mx02.wav','rb').read()[44:]
b=open('b.wav','rb').read()[44:]; u=open('mx03.wav','rb').read()[44:]
sys.exit(0 if t[:len(a)]==a and u[:len(b)]==b else 1)"; check $? "audio tracks: the same sound as the WAV files"
$T get mixed.cue "[Audio tracks]/Track 02.wav" t2.wav
python3 -c "
import sys
a=open('a.wav','rb').read()[44:]; t=open('t2.wav','rb').read()[44:]
sys.exit(0 if t[:len(a)]==a else 1)"; check $? "DIM extracts an audio track as WAV"

echo "== El Torito"
xorriso -as mkisofs -quiet -R -J -b boot/boot.img -no-emul-boot -boot-load-size 4 -boot-info-table -o boot.iso src 2>/dev/null
$T rebuild boot.iso boot2.iso iso,joliet,rr >/dev/null
xorriso -indev boot2.iso -report_el_torito plain 2>/dev/null | grep -q "boot-info-table"; check $? "the boot image and its info table"
python3 -c "
import struct,sys
d=open('boot2.iso','rb').read()
cat=struct.unpack('<I',d[17*2048+0x47:17*2048+0x4b])[0]
lba=struct.unpack('<I',d[cat*2048+40:cat*2048+44])[0]
pvd,f,l,_=struct.unpack('<IIII',d[lba*2048+8:lba*2048+24])
sys.exit(0 if pvd==16 and f==lba and l==2048 else 1)"; check $? "the info table says where it is now"

echo "== Sessions"
cp u0102.iso app.iso
mkdir -p add/added; echo "session 2" > add/added/new.txt
$T append app.iso add hello.txt >/dev/null
xorriso -indev app.iso -find / -exec lsdl 2>/dev/null > app.txt
grep -q "/added/new.txt" app.txt && ! grep -q "/hello.txt" app.txt; check $? "xorriso sees the new session"
7z l -tUDF app.iso 2>/dev/null | grep -q "new.txt"; check $? "7-Zip sees it in UDF"
$T ls app.iso scan | sed -n '/Earlier sessions/,$p' | grep -q "hello.txt"; check $? "DIM finds the file of the earlier session"
cp raw.bin rapp.bin; sed 's/raw.bin/rapp.bin/' raw.cue > rapp.cue
$T append rapp.cue add hello.txt >/dev/null
grep -q "REM SESSION 02" rapp.cue; check $? "BIN/CUE: a second session in the CUE sheet"
python3 edc.py rapp.bin; check $? "BIN/CUE: the new sectors have a right EDC"
$T ls rapp.cue > rapp.txt
grep -q "new.txt" rapp.txt && sed -n '/Earlier sessions/,$p' rapp.txt | grep -q "hello.txt"; check $? "BIN/CUE: both sessions"
rm -f ms.iso; mkdir -p extra; echo x > extra/x.txt
xorriso -dev ms.iso -map src / -commit -map extra /extra -rm /hello.txt -commit >/dev/null 2>&1
$T ls ms.iso scan | sed -n '/Earlier sessions/,$p' | grep -q "hello.txt"; check $? "an image grown by xorriso: its first session"

echo "== Reading a drive (simulated: bad, flaky and noisy sectors)"
$T dump "rr.iso|bad=40,41|flaky=30" d0.iso > d0.txt
grep -q "bad 3" d0.txt; check $? "by default no slow tries: the flaky sector stays bad"
$T dump "rr.iso|bad=40,41|flaky=30" d1.iso slow > d1.txt
grep -q "bad 2" d1.txt && [ -f d1.iso.map ]; check $? "tried again slowly: two bad sectors in the map, the flaky one read"
$T dump "rr.iso" d1.iso > d2.txt
cmp -s d1.iso rr.iso && [ ! -f d1.iso.map ]; check $? "read again later: the image is complete"
$T dump "mixed.cue|noisy=20,21" d3.cue raw > d3.txt
grep -q "bad 0 corrected 2" d3.txt; check $? "raw sectors corrected with ECC"
python3 edc.py d3.bin; check $? "and they are right"
exit $fail
