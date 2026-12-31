#!/bin/zsh
# Copia o driver para o Mac e reinicia o áudio. Pede a senha de administrador numa janela do macOS.
# Passa por uma pasta temporária: com a senha, o macOS não deixa ler direto da Mesa.
set -e
O="$(cd "$(dirname "$0")/.." && pwd)/build/MicRelogio.driver"
D=/Library/Audio/Plug-Ins/HAL/MicRelogio.driver
codesign --verify --strict "$O"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
ditto --noextattr --norsrc "$O" "$T/MicRelogio.driver"
codesign --verify --strict "$T/MicRelogio.driver"
osascript -e "do shell script \"rm -rf '$D' && cp -R '$T/MicRelogio.driver' '$D' && chown -R root:wheel '$D' && chmod -R go-w '$D' && killall coreaudiod\" with prompt \"Watch Mic adds the Apple Watch microphone to this Mac. Sound stops for a moment.\" with administrator privileges"
