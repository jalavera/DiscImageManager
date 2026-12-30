#!/bin/bash
# Makes the Linux packages of Disc Image Manager from a compiled program:
#  - DiscImageManager-linux-<cpu>-<version>.tar.gz  (the program, to run anywhere)
#  - discimagemanager_<version>_<arch>.deb           (to install on Ubuntu, Mint,
#    Debian... with the menu entry and the icon)
# Usage: make-linux-packages.sh <program> <version> <amd64|arm64> <folder for them> [DIMConsole]
# (DIMConsole, the console and its command line, goes in too if it is given:
#  as dimconsole in the .deb)
# Needs dpkg-deb (any Debian or Ubuntu has it). The program needs glibc 2.34 or
# later when built on Ubuntu 24.04: Ubuntu 22.04, Debian 12, Mint 21 and later.
set -e
BIN="$1"; VER="$2"; ARCH="$3"; OUT="$4"; CON="$5"
[ -f "$BIN" ] && [ -n "$VER" ] && [ -n "$ARCH" ] && [ -n "$OUT" ] || { echo "Usage: $0 <program> <version> <amd64|arm64> <folder>"; exit 1; }
HERE=$(cd "$(dirname "$0")" && pwd)
case "$ARCH" in amd64) CPU=x86_64;; arm64) CPU=aarch64;; *) CPU=$ARCH;; esac
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT

# The program on its own
mkdir -p "$W/tar/DiscImageManager"
install -m 755 "$BIN" "$W/tar/DiscImageManager/DiscImageManager"
cp "$HERE/discimagemanager.png" "$W/tar/DiscImageManager/"
[ -n "$CON" ] && install -m 755 "$CON" "$W/tar/DiscImageManager/DIMConsole"
tar -C "$W/tar" -czf "$OUT/DiscImageManager-linux-$CPU-$VER.tar.gz" DiscImageManager

# The .deb
D="$W/deb"
mkdir -p "$D/DEBIAN" "$D/usr/lib/discimagemanager" "$D/usr/bin" \
         "$D/usr/share/applications" "$D/usr/share/icons/hicolor/256x256/apps"
install -m 755 "$BIN" "$D/usr/lib/discimagemanager/DiscImageManager"
ln -s ../lib/discimagemanager/DiscImageManager "$D/usr/bin/discimagemanager"
if [ -n "$CON" ]; then
  install -m 755 "$CON" "$D/usr/lib/discimagemanager/DIMConsole"
  ln -s ../lib/discimagemanager/DIMConsole "$D/usr/bin/dimconsole"
fi
install -m 644 "$HERE/discimagemanager.png" "$D/usr/share/icons/hicolor/256x256/apps/discimagemanager.png"
cat > "$D/usr/share/applications/discimagemanager.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=Disc Image Manager
Comment=Disc, tape and CD images of retro computers
Comment[ca]=Imatges de disc, cinta i CD d'ordinadors clàssics
Exec=discimagemanager %f
Icon=discimagemanager
Terminal=false
Categories=Utility;Emulator;
DESKTOP
SIZE=$(du -sk "$D/usr" | cut -f1)
cat > "$D/DEBIAN/control" <<CONTROL
Package: discimagemanager
Version: $VER
Architecture: $ARCH
Maintainer: jalavera <jalavera@users.noreply.github.com>
Installed-Size: $SIZE
Depends: libc6 (>= 2.34), libgtk2.0-0 | libgtk2.0-0t64
Recommends: pulseaudio-utils | alsa-utils
Section: utils
Priority: optional
Homepage: https://github.com/jalavera/DiscImageManager
Description: Disc, tape and CD images of retro computers
 Disc Image Manager (fork of jalavera) reads and writes the disc and tape
 images of Acorn, Commodore, Amstrad, Sinclair, MSX, Dragon, Amiga and DOS
 machines, and CD, DVD and Blu-ray images.
CONTROL
dpkg-deb --root-owner-group --build "$D" "$OUT/discimagemanager_${VER}_$ARCH.deb" >/dev/null
echo "$OUT/DiscImageManager-linux-$CPU-$VER.tar.gz"
echo "$OUT/discimagemanager_${VER}_$ARCH.deb"
