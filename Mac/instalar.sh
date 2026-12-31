#!/bin/zsh
# Deixa o receptor abrindo com o Mac. Para tirar: Mac/instalar.sh remover
set -e
cd "$(dirname "$0")/.."
. ./ajustes.sh
NOME=$ID.receptor
PASTA="$HOME/Library/Application Support/MicRelogio"
PLIST="$HOME/Library/LaunchAgents/$NOME.plist"
parar() {
  launchctl bootout gui/$(id -u)/$NOME 2>/dev/null || true
  for i in 1 2 3 4 5 6 7 8 9 10; do launchctl print gui/$(id -u)/$NOME >/dev/null 2>&1 || return 0; sleep 0.5; done
}
if [ "$1" = remover ]; then parar; rm -f "$PLIST" "$PASTA/receptor"; echo "Receiver removed."; exit 0; fi
# Assinatura fixa: a permissão de ouvir o som do Mac (filtro de eco) fica presa a ela e sobrevive à próxima versão.
cp Mac/Info.plist build/receptor.plist
plutil -replace CFBundleIdentifier -string $NOME build/receptor.plist
swiftc -O -swift-version 5 -o build/receptor-instalar Mac/*.swift Relogio/Config.swift \
  -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker build/receptor.plist 2> build/receptor-erros.log || { grep error: build/receptor-erros.log; echo "Did not compile. The receiver you had keeps running."; exit 1; }
codesign -f -s "$ASSINATURA" -i $NOME build/receptor-instalar || { echo "Did not sign. The receiver you had keeps running."; exit 1; }
parar
mkdir -p "$PASTA" "$HOME/Library/LaunchAgents"
install -m 700 build/receptor-instalar "$PASTA/receptor"
cat > "$PLIST" <<F
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$NOME</string>
<key>ProgramArguments</key><array><string>$PASTA/receptor</string></array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><true/>
<key>ProcessType</key><string>Interactive</string>
<key>StandardOutPath</key><string>$HOME/Library/Logs/MicRelogio.log</string>
<key>StandardErrorPath</key><string>$HOME/Library/Logs/MicRelogio.log</string>
</dict></plist>
F
plutil -lint "$PLIST" >/dev/null
launchctl bootstrap gui/$(id -u) "$PLIST"
echo "Receiver installed. It starts with your Mac."
