#!/bin/zsh
# Instala tudo: o microfone no Mac, o app no relógio e o receptor que liga os dois. Pode rodar de novo para atualizar.
set -e
cd "$(dirname "$0")"
xcrun --find devicectl >/dev/null 2>&1 || { echo "Install Xcode first (the App Store one, not only the command line tools), and open it once."; exit 1; }
. ./ajustes.sh
D=/Library/Audio/Plug-Ins/HAL/MicRelogio.driver
versao() { plutil -extract CFBundleVersion raw "$1/Contents/Info.plist" 2>/dev/null || true; }
echo "1/3 Microphone on this Mac"
if [ "$(versao $D)" = "$(plutil -extract CFBundleVersion raw Driver/Info.plist)" ]; then echo "Already installed."; else Driver/compilar.sh && Driver/instalar.sh; fi
echo "2/3 App on the watch"
Relogio/instalar.sh
echo "3/3 Receiver on this Mac"
Mac/instalar.sh
echo "Done. Open Watch Mic once on the watch and allow the microphone. Then pick \"Apple Watch\" as the microphone in any app."
