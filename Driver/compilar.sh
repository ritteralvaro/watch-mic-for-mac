#!/bin/zsh
set -e
cd "$(dirname "$0")/.."
. ./ajustes.sh
B=build/MicRelogio.driver
rm -rf $B; mkdir -p $B/Contents/MacOS; cp Driver/Info.plist $B/Contents/
plutil -replace CFBundleIdentifier -string "$ID.driver" $B/Contents/Info.plist
clang -O2 -Wall -Wno-unused -bundle -arch arm64 -arch x86_64 -mmacosx-version-min=14.0 -fvisibility=hidden -framework CoreAudio -framework CoreFoundation -o $B/Contents/MacOS/MicRelogio Driver/MicRelogio.c
codesign --force --timestamp=none --options runtime -s "$ASSINATURA" $B
codesign --verify --strict $B
clang -Wno-everything -o build/teste-driver Driver/teste.c -framework CoreAudio -framework CoreFoundation
build/teste-driver $B/Contents/MacOS/MicRelogio
