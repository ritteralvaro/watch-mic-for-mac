#!/bin/zsh
# Tira do Mac o receptor e o microfone. O app do relógio sai como qualquer outro: segure o ícone e apague.
set -e
cd "$(dirname "$0")"
Mac/instalar.sh remover
D=/Library/Audio/Plug-Ins/HAL/MicRelogio.driver
if [ -d $D ]; then osascript -e "do shell script \"rm -rf '$D' && killall coreaudiod\" with prompt \"Watch Mic removes the Apple Watch microphone from this Mac. Sound stops for a moment.\" with administrator privileges" >/dev/null; fi
echo "Removed. Delete Watch Mic from the watch like any other app."
